data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account = data.aws_caller_identity.current.account_id
  region  = data.aws_region.current.region
  stage   = "control"
  operators = distinct(flatten([for project in values(var.projects) : [
    for operator in values(project.operators) : operator.arn if !contains(operator.roles, "canary_operator")
  ]]))
  canary_project = try(var.canary.project, "")
  canary_operators = distinct(flatten([
    for name, project in var.projects : [for operator in values(project.operators) : operator.arn
    if contains(operator.roles, "canary_operator") && name == local.canary_project]
  ]))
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
  api_clients  = distinct(concat(local.operators, local.canary_operators, flatten(values(local.publisher_principals)), [for worker in aws_iam_role.worker : worker.arn]))
  canary_bound = try(var.canary.worker_version != null, false)
  canary_armed = local.canary_bound && try(var.canary.worker_concurrency == 1, false)
  canary_worker_version_arn = local.canary_bound ? format("arn:aws:lambda:%s:%s:function:%s:%s", local.region, local.account,
  aws_iam_role.worker[local.canary_project].name, var.canary.worker_version) : ""
  canary_route = "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/POST/v1/projects/${local.canary_project}/operations/*/canary"

  ssm_enrolled = {
    for project, route in var.ssm_qualifications : project => route
    if try(local.ci_publishers[project][route.deployment].source_repository != "", false)
  }
  ssm_worker_names = {
    for project, route in local.ssm_enrolled :
    project => format("arn:aws:lambda:%s:%s:function:%s", local.region, local.account, aws_iam_role.worker[project].name)
  }
  ssm_worker_bindings = {
    for project, route in local.ssm_enrolled : project => jsonencode({
      project             = project
      deployment          = route.deployment
      account_id          = route.account_id
      target              = route.target
      smoke_document      = route.smoke_document
      source_repository   = local.ci_publishers[project][route.deployment].source_repository
      policy_revision     = local.ci_publishers[project][route.deployment].policy_revision
      worker_function_arn = local.ssm_worker_names[project]
      worker_role_id      = aws_iam_role.worker[project].unique_id
    })
  }
  ssm_active = {
    for project, route in local.ssm_enrolled : project => {
      deployment     = route.deployment
      worker_arn     = format("%s:%s", local.ssm_worker_names[project], route.worker_version)
      binding_digest = format("sha256:%s", sha256(local.ssm_worker_bindings[project]))
    } if route.enabled
  }
  ssm_worker_routes = {
    for project in keys(local.ssm_active) : project => [
      for action in ["claim", "report"] :
      "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/POST/v1/projects/${project}/operations/*/${action}"
    ]
  }

  worker_routes = {
    for project in keys(var.projects) : project => "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/GET/v1/projects/${project}/operations/*"
  }
  worker_route_documents = {
    for project, read in local.worker_routes : project => (
      local.canary_armed && project == local.canary_project ?
      jsonencode([read, "${local.canary_route}/claim", "${local.canary_route}/report"]) :
      contains(keys(local.ssm_active), project) ? jsonencode(concat([read], local.ssm_worker_routes[project])) :
      contains(local.active_release_projects, project) ? jsonencode(concat([read], local.release_worker_routes[project])) : jsonencode(read)
    )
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
  # Every function that runs with a project's Worker role.
  worker_functions = {
    for project in keys(var.projects) : project => [
      for name in concat([aws_iam_role.worker[project].name], [for key, release in local.releases : local.release_names[key] if release.project == project]) :
      "arn:aws:lambda:${local.region}:${local.account}:function:${name}"
    ]
  }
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

resource "aws_api_gateway_rest_api_policy" "private" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = "execute-api:/*",
      Condition = { StringNotEquals = { "aws:SourceVpce" = var.network.api_endpoint } } },
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = "execute-api:/*",
      Condition = { ArnNotEquals = { "aws:PrincipalArn" = local.api_clients } } },
      { Effect = "Allow", Principal = { AWS = local.operators }, Action = "execute-api:Invoke", Resource = "execute-api:/*" },
      ], [for project, role in aws_iam_role.worker : {
        Effect = "Allow", Principal = { AWS = role.arn }, Action = "execute-api:Invoke", Resource = jsondecode(local.worker_route_documents[project])
        }], jsondecode(var.canary == null ? "[]" : local.canary_armed ? jsonencode([
          { Effect = "Allow", Principal = { AWS = local.canary_operators }, Action = "execute-api:Invoke",
          Resource = "${local.canary_route}/wake" },
          { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", NotResource = "${local.canary_route}/wake",
          Condition = { ArnEquals = { "aws:PrincipalArn" = local.canary_operators } } },
          ]) : jsonencode([
          { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = "execute-api:/*",
          Condition = { ArnEquals = { "aws:PrincipalArn" = local.canary_operators } } },
          ])), flatten([for project, roles in local.publisher_principals : [
          { Effect = "Allow", Principal = { AWS = roles }, Action = "execute-api:Invoke", Resource = jsondecode(local.publisher_route_documents[project]) },
          { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", NotResource = jsondecode(local.publisher_route_documents[project]),
          Condition = { ArnEquals = { "aws:PrincipalArn" = roles } } },
    ]]))
  })
  lifecycle {
    precondition {
      condition = (
        length(setintersection(toset(flatten([for config in values(var.projects) : keys(config.operators)])),
        toset(flatten([for ids in values(local.publisher_roles) : tolist(ids)])))) == 0 &&
        length(setintersection(toset(concat(local.operators, local.canary_operators)),
        toset(flatten(values(local.publisher_principals))))) == 0 &&
        length(flatten([for ids in values(local.publisher_roles) : tolist(ids)])) ==
        length(distinct(flatten([for ids in values(local.publisher_roles) : tolist(ids)]))) &&
        length(flatten(values(local.publisher_principals))) == length(distinct(flatten(values(local.publisher_principals)))) &&
        (!local.canary_bound || !contains(keys(local.ci_publishers), local.canary_project))
      )
      error_message = "CI publisher roles must be distinct from operators and canary projects and exclusive to one project."
    }
    precondition {
      condition = (
        length(local.ssm_enrolled) == length(var.ssm_qualifications) &&
        alltrue([for project, route in local.ssm_enrolled :
          project != local.canary_project && route.account_id != local.account &&
          startswith(local.ci_publishers[project][route.deployment].source_repository,
          format("%s.dkr.ecr.%s.amazonaws.com/", route.account_id, route.target.region))
        ])
      )
      error_message = "Each private SSM qualification requires a distinct workload account and the enrolled publisher repository for the exact project and deployment."
    }
    precondition {
      condition = (
        length(local.releases) == length(flatten([for deployments in values(local.release_enrollment) : keys(deployments)])) &&
        alltrue([for release in values(local.releases) :
          try(local.ci_publishers[release.project][release.deployment].source_repository == release.stages[0].repository, false) &&
          !contains(keys(var.ssm_qualifications), release.project) && release.project != local.canary_project
        ])
      )
      error_message = "Each release needs its project, a publisher for its deployment that pushes to the first stage's repository, and no SSM qualification or canary in the same project."
    }
    precondition {
      condition = var.canary == null ? length(local.canary_operators) == 0 : (
        length(local.canary_operators) == 1 &&
        can(regex("^arn:aws:lambda:${local.region}:${local.account}:function:[A-Za-z0-9_-]+$", var.canary.function_arn)) &&
        can(regex("^arn:aws:iam::${local.account}:role/[A-Za-z0-9+=,.@_-]+$", var.canary.provider_role_arn)) &&
        can(regex("^arn:aws:kms:${local.region}:${local.account}:key/[a-f0-9-]{36}$", var.canary.issuer_key_arn)) &&
        !contains([var.storage.linked_bucket, var.storage.backup_bucket, var.storage.fence_bucket], var.canary.marker_bucket)
      )
      error_message = "Bind one isolated canary operator and a same-account target, provider role and key. Use a dedicated marker bucket."
    }
    precondition {
      condition = alltrue(flatten([for name, project in var.projects : [
        for operator in values(project.operators) :
        !contains(operator.roles, "canary_operator") || (name == local.canary_project && length(operator.roles) == 1)
      ]]))
      error_message = "The canary operator must have a dedicated API role in the selected project."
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
      policy  = aws_api_gateway_rest_api_policy.private.policy
    }))
  }
  depends_on = [aws_lambda_permission.private]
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
  timeout           = var.canary == null ? 12 : 27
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

resource "aws_cloudwatch_log_group" "worker" {
  for_each          = var.projects
  name              = "/aws/lambda/${aws_iam_role.worker[each.key].name}"
  retention_in_days = 14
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
      { Effect = "Allow", Action = local.vpc_permissions, Resource = "*" },
      # Lambda needs these to connect the function. Its calls do not carry the
      # function's ARN, and those of the function's code do. The ARN has no version.
      { Effect = "Deny", Action = local.vpc_permissions, Resource = "*", Condition = { ArnEquals = { "lambda:SourceFunctionArn" = local.worker_functions[each.key] } } },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.worker[each.key].arn}:*" },
      ], [for key, release in local.releases : {
        Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.release_worker[key].arn}:*"
        } if release.project == each.key], [for statement in [
        { Effect = "Allow", Action = "sts:AssumeRole", Resource = try(local.release_roles[each.key], []) },
        { Effect = "Deny", Action = "sts:AssumeRole", NotResource = try(local.release_roles[each.key], []) }
      ] : statement if contains(local.active_release_projects, each.key)], local.canary_armed && each.key == local.canary_project ? [
      { Effect = "Allow", Action = "sts:AssumeRole", Resource = var.canary.provider_role_arn }
      ] : [], contains(keys(local.ssm_active), each.key) ? [
      { Effect = "Allow", Action = "sts:AssumeRole", Resource = local.ssm_enrolled[each.key].target.deployment_role },
      { Effect = "Deny", Action = "sts:AssumeRole", NotResource = local.ssm_enrolled[each.key].target.deployment_role }
    ] : [])
  })
}

resource "aws_lambda_function" "worker" {
  for_each                       = var.projects
  function_name                  = aws_iam_role.worker[each.key].name
  role                           = aws_iam_role.worker[each.key].arn
  package_type                   = "Image"
  image_uri                      = var.images.worker
  architectures                  = ["arm64"]
  memory_size                    = 128
  timeout                        = contains(keys(local.ssm_enrolled), each.key) ? 120 : 12
  publish                        = each.key == local.canary_project || contains(keys(local.ssm_enrolled), each.key)
  reserved_concurrent_executions = each.key == local.canary_project ? var.canary.worker_concurrency : contains(keys(local.ssm_active), each.key) ? 1 : 0
  vpc_config {
    subnet_ids         = var.network.subnets
    security_group_ids = [var.network.egress_security_group]
  }
  environment {
    variables = merge({
      JAWS_WORKER_MODE        = each.key == local.canary_project ? "private-api-canary" : contains(keys(local.ssm_enrolled), each.key) ? "private-api-ssm" : "private-api-paused"
      BEACON_DISPATCH_ENABLED = "false"
      PROJECT                 = each.key
      BEACON_URL              = aws_api_gateway_stage.beacon.invoke_url
      }, each.key == local.canary_project ? {
      JAWS_CANARY_RUN_ID            = var.canary.run_id
      JAWS_CANARY_WORKER_ARN        = "arn:aws:lambda:${local.region}:${local.account}:function:${aws_iam_role.worker[each.key].name}"
      JAWS_CANARY_FUNCTION_ARN      = var.canary.function_arn
      JAWS_CANARY_ALIAS             = var.canary.alias
      JAWS_CANARY_PROVIDER_ROLE     = var.canary.provider_role_arn
      JAWS_CANARY_ISSUER_PUBLIC_KEY = var.canary.issuer_public_key
      } : {}, contains(keys(local.ssm_enrolled), each.key) ? {
      JAWS_SSM_BINDING = local.ssm_worker_bindings[each.key]
    } : {})
  }
  lifecycle {
    postcondition {
      condition     = contains(keys(local.ssm_active), each.key) ? self.version == local.ssm_enrolled[each.key].worker_version : true
      error_message = "Enable SSM qualification only for the exact Worker version previously staged and reviewed."
    }
    postcondition {
      condition     = each.key != local.canary_project || !local.canary_bound ? true : self.version == var.canary.worker_version
      error_message = "Arm only the exact numbered Worker previously staged and reviewed."
    }
  }
  depends_on = [aws_iam_role_policy.worker]
}

output "beacon_url" {
  value = aws_api_gateway_stage.beacon.invoke_url
}

output "canary_worker_version" {
  value = var.canary == null ? null : aws_lambda_function.worker[local.canary_project].version
}

output "ssm_worker_versions" {
  value = {
    for project in keys(local.ssm_enrolled) : project => aws_lambda_function.worker[project].version
  }
}
