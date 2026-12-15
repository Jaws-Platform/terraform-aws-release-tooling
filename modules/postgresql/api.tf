data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account   = data.aws_caller_identity.current.account_id
  region    = data.aws_region.current.region
  stage     = "control"
  operators = distinct(flatten([for project in values(var.projects) : [for operator in values(project.operators) : operator.arn]]))
  publisher_principals = {
    for project, config in var.projects : project => distinct([for publisher in values(config.publishers) : publisher.role_arn])
    if length(config.publishers) > 0
  }
  publisher_roles = {
    for project, config in var.projects : project => toset([for publisher in values(config.publishers) : publisher.role_id])
  }
  ci_publishers = {
    for project, config in var.projects : project => {
      for operation, publisher in config.publishers : operation => {
        publisher_role_id = publisher.role_id
        source_repository = publisher.source_repository
        policy_revision   = publisher.policy_revision
      }
    } if length(config.publishers) > 0
  }
  publisher_routes = {
    for project in keys(local.publisher_principals) : project => "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/POST/v1/projects/${project}/operations"
  }
  # CI follows the releases that it submits. Beacon shows a publisher nothing else.
  publisher_route_documents = {
    for project, submit in local.publisher_routes : project =>
    contains(local.release_projects, project) ? jsonencode([submit, local.worker_routes[project]]) : jsonencode(submit)
  }
  api_clients = distinct(concat(local.operators, flatten(values(local.publisher_principals)), [for worker in aws_iam_role.worker : worker.arn]))

  worker_routes = {
    for project in keys(var.projects) : project => "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/GET/v1/projects/${project}/operations/*"
  }
  worker_route_documents = {
    for project, read in local.worker_routes : project =>
    contains(local.active_release_projects, project) ? jsonencode(concat([read], local.release_worker_routes[project])) : jsonencode(read)
  }
  grants = {
    for project, config in var.projects : project => merge(
      { for id, operator in config.operators : id => sort(tolist(operator.roles)) },
      { for id in local.publisher_roles[project] : id => ["publisher"] },
      { (aws_iam_role.worker[project].unique_id) = ["worker"] },
    )
  }
  lambda_trust = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
  # Every function that runs with a project's Worker role: one for each of its releases.
  worker_functions = {
    for project in keys(var.projects) : project => [
      for key, release in local.releases : "arn:aws:lambda:${local.region}:${local.account}:function:${local.release_names[key]}" if release.project == project
    ]
  }
  # AWS stores this policy with whole ARNs in place of "execute-api:/*", and a
  # single principal without a list. Written that way, a plan finds no change.
  any_route = "${aws_api_gateway_rest_api.beacon.execution_arn}/*"
  vpc_permissions = ["ec2:CreateNetworkInterface", "ec2:DescribeNetworkInterfaces", "ec2:DescribeSubnets",
  "ec2:DeleteNetworkInterface", "ec2:AssignPrivateIpAddresses", "ec2:UnassignPrivateIpAddresses"]
}

resource "aws_api_gateway_rest_api" "beacon" {
  name = "${var.installation}-beacon"
  endpoint_configuration {
    types            = ["PRIVATE"]
    vpc_endpoint_ids = [var.network.api_endpoint]
  }
}

# The private API's policy, as the module writes it. AWS hands it back in its
# own form, so the deployment hashes this document, never the resource's value.
locals {
  private_api_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = local.any_route,
      Condition = { StringNotEquals = { "aws:SourceVpce" = var.network.api_endpoint } } },
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = local.any_route,
      Condition = { ArnNotEquals = { "aws:PrincipalArn" = local.api_clients } } },
      { Effect = "Allow", Principal = { AWS = try(one(local.operators), local.operators) }, Action = "execute-api:Invoke", Resource = local.any_route },
      ], [for project, role in aws_iam_role.worker : {
        Effect = "Allow", Principal = { AWS = role.arn }, Action = "execute-api:Invoke", Resource = jsondecode(local.worker_route_documents[project])
        }], flatten([for project, roles in local.publisher_principals : [
          { Effect = "Allow", Principal = { AWS = try(one(roles), roles) }, Action = "execute-api:Invoke", Resource = jsondecode(local.publisher_route_documents[project]) },
          { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", NotResource = jsondecode(local.publisher_route_documents[project]),
          Condition = { ArnEquals = { "aws:PrincipalArn" = try(one(roles), roles) } } },
    ]]))
  })
}

resource "aws_api_gateway_rest_api_policy" "private" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  policy      = local.private_api_policy
  lifecycle {
    precondition {
      condition = (
        length(setintersection(toset(flatten([for config in values(var.projects) : keys(config.operators)])),
        toset(flatten([for ids in values(local.publisher_roles) : tolist(ids)])))) == 0 &&
        length(setintersection(toset(local.operators), toset(flatten(values(local.publisher_principals))))) == 0 &&
        length(flatten([for ids in values(local.publisher_roles) : tolist(ids)])) ==
        length(distinct(flatten([for ids in values(local.publisher_roles) : tolist(ids)]))) &&
        length(flatten(values(local.publisher_principals))) == length(distinct(flatten(values(local.publisher_principals))))
      )
      error_message = "CI publisher roles must be distinct from operators and exclusive to one project."
    }
    precondition {
      condition = (
        length(local.releases) == length(flatten([for deployments in values(local.release_enrollment) : keys(deployments)])) &&
        alltrue([for release in values(local.releases) :
          try(local.ci_publishers[release.project][release.deployment].source_repository == release.stages[0].repository, false)
        ])
      )
      error_message = "Each release needs its project, and a publisher for its deployment that pushes to the first stage's repository."
    }
  }
}

resource "aws_api_gateway_deployment" "beacon" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  triggers = {
    configuration = sha256(jsonencode({
      paths   = local.private_routes
      methods = aws_api_gateway_method.private
      routes  = aws_api_gateway_integration.private
      policy  = local.private_api_policy
    }))
  }
  depends_on = [aws_lambda_permission.private, aws_api_gateway_rest_api_policy.private]
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "beacon" {
  rest_api_id   = aws_api_gateway_rest_api.beacon.id
  stage_name    = local.stage
  deployment_id = aws_api_gateway_deployment.beacon.id
}

resource "aws_security_group" "proxy" {
  name   = "${var.installation}-beacon-origin-client"
  vpc_id = var.network.vpc_id
}

resource "aws_security_group" "origin" {
  name   = "${var.installation}-beacon-origin"
  vpc_id = var.network.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "origin" {
  security_group_id            = aws_security_group.origin.id
  referenced_security_group_id = aws_security_group.proxy.id
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
}

resource "aws_vpc_security_group_egress_rule" "proxy_origin" {
  security_group_id            = aws_security_group.proxy.id
  referenced_security_group_id = aws_security_group.origin.id
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
}

resource "aws_iam_role" "proxy" {
  name               = "${var.installation}-beacon-proxy"
  assume_role_policy = local.lambda_trust
}

resource "aws_cloudwatch_log_group" "proxy" {
  name              = "/aws/lambda/${var.installation}-beacon-proxy"
  retention_in_days = 14
}

resource "aws_iam_role_policy" "proxy" {
  role = aws_iam_role.proxy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = var.secrets.proxy_secret_arn },
      { Effect = "Allow", Action = local.vpc_permissions, Resource = "*" },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.proxy.arn}:*" },
    ]
  })
}

resource "aws_lambda_function" "proxy" {
  function_name     = "${var.installation}-beacon-proxy"
  role              = aws_iam_role.proxy.arn
  runtime           = "python3.12"
  handler           = "proxy.handler"
  memory_size       = 128
  timeout           = 12
  s3_bucket         = var.proxy_package.bucket
  s3_key            = var.proxy_package.key
  s3_object_version = var.proxy_package.version
  source_code_hash  = var.proxy_package.sha256_base64
  vpc_config {
    subnet_ids         = var.network.subnets
    security_group_ids = [aws_security_group.proxy.id, var.network.egress_security_group]
  }
  environment {
    variables = merge({
      API_ID           = aws_api_gateway_rest_api.beacon.id
      API_STAGE        = local.stage
      API_ENDPOINT     = var.network.api_endpoint
      BEACON_HOST      = "${aws_service_discovery_service.beacon.name}.${var.network.discovery_domain}"
      PROXY_TLS_SECRET = var.secrets.proxy_secret_arn
    }, local.public_enabled ? { PUBLIC_API_ID = aws_api_gateway_rest_api.public[0].id } : {})
  }
  depends_on = [aws_iam_role_policy.proxy]
}

resource "aws_iam_role" "worker" {
  for_each           = var.projects
  name               = "${var.installation}-worker-${substr(sha256(each.key), 0, 12)}"
  assume_role_policy = local.lambda_trust
}

resource "aws_iam_role_policy" "worker" {
  for_each = var.projects
  role     = aws_iam_role.worker[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Allow", Action = "execute-api:Invoke", Resource = jsondecode(local.worker_route_documents[each.key]) },
      { Effect = "Deny", Action = "execute-api:Invoke", NotResource = jsondecode(local.worker_route_documents[each.key]) },
      { Effect = "Deny", Action = "lambda:InvokeFunction", Resource = aws_lambda_function.proxy.arn },
      # Lambda needs these to connect a function. Its calls do not carry the
      # function's ARN, and those of the function's code do. The ARN has no version.
      # A project without a release has no function, and so no network permissions.
      ], flatten([for functions in [local.worker_functions[each.key]] : [
        { Effect = "Allow", Action = local.vpc_permissions, Resource = "*" },
        { Effect = "Deny", Action = local.vpc_permissions, Resource = "*", Condition = { ArnEquals = { "lambda:SourceFunctionArn" = functions } } },
        ] if length(functions) > 0]), [for key, release in local.releases : {
        Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.release_worker[key].arn}:*"
        } if release.project == each.key], [for statement in [
        { Effect = "Allow", Action = "sts:AssumeRole", Resource = try(local.release_roles[each.key], []) },
        { Effect = "Deny", Action = "sts:AssumeRole", NotResource = try(local.release_roles[each.key], []) }
    ] : statement if contains(local.active_release_projects, each.key)])
  })
}

output "beacon_url" {
  value = aws_api_gateway_stage.beacon.invoke_url
}
