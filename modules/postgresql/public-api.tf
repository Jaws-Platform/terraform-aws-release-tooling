locals {
  public_publisher_principals = {
    for project, config in var.projects : project => distinct([
      for publisher in values(config.publishers) : publisher.role_arn if publisher.public_admission
    ]) if anytrue([for publisher in values(config.publishers) : publisher.public_admission])
  }
  public_publisher_routes = {
    for project in keys(local.public_publisher_principals) :
    project => "${aws_api_gateway_rest_api.public[0].execution_arn}/${local.stage}/POST/v1/projects/${project}/operations"
  }

  # An operator may opt in to the public API, to look after releases from
  # outside the Tooling network. Each route takes the operators whose role it
  # needs, as Beacon does. CI reads the releases that it submits there.
  public_operators = {
    for project, config in var.projects : project => [for operator in values(config.operators) : operator if operator.public]
    if anytrue([for operator in values(config.operators) : operator.public])
  }
  public_release_actions = {
    read     = { method = "GET", path = "", role = "reader" }
    approval = { method = "POST", path = "/approval", role = "issuer" }
    cancel   = { method = "POST", path = "/cancel", role = "canceller" }
    retry    = { method = "POST", path = "/retry", role = "canceller" }
  }
  public_release_routes = merge([for project in local.release_projects : {
    for action, route in local.public_release_actions : "${project}/${action}" => merge(route, {
      project = project
      action  = action
      principals = distinct(concat(
        action == "read" ? try(local.public_publisher_principals[project], []) : [],
        [for operator in try(local.public_operators[project], []) : operator.arn if contains(operator.roles, route.role)],
      ))
    })
  }]...)
  public_releases = {
    for key, route in local.public_release_routes : key => merge(route, {
      arn = "${aws_api_gateway_rest_api.public[0].execution_arn}/${local.stage}/${route.method}/v1/projects/${route.project}/operations/*${route.path}"
    }) if length(route.principals) > 0
  }
  # A policy has room for 8,192 characters, so the routes of a project that have
  # the same callers share their statements.
  public_callers = {
    for route in concat(
      [for project, principals in local.public_publisher_principals : { project = project, arn = local.public_publisher_routes[project], principals = principals }],
      [for route in values(local.public_releases) : { project = route.project, arn = route.arn, principals = route.principals }],
    ) : "${route.project} ${jsonencode(route.principals)}" => merge(route, { key = "${route.project} ${jsonencode(route.principals)}" })...
  }
  public_resources = {
    for key, callers in local.public_callers : key => jsondecode(length(callers) == 1 ? jsonencode(callers[0].arn) : jsonencode(callers[*].arn))
  }
  public_release_projects = toset([for route in values(local.public_release_routes) : route.project if length(route.principals) > 0])
  public_projects         = setunion(keys(local.public_publisher_principals), keys(local.public_operators))
  public_enabled          = length(local.public_projects) > 0
}

resource "aws_api_gateway_rest_api" "public" {
  count = local.public_enabled ? 1 : 0
  name  = "${var.installation}-beacon-public"

  endpoint_configuration { types = ["REGIONAL"] }
}

resource "aws_api_gateway_rest_api_policy" "public" {
  count       = local.public_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = flatten([for callers in values(local.public_callers) : [
      { Effect = "Allow", Principal = { AWS = callers[0].principals }, Action = "execute-api:Invoke", Resource = local.public_resources[callers[0].key] },
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = local.public_resources[callers[0].key],
      Condition = { ArnNotEquals = { "aws:PrincipalArn" = callers[0].principals } } },
    ]])
  })

  lifecycle {
    precondition {
      condition = alltrue(flatten([
        for config in values(var.projects) : [
          for entry in values(config.publishers) : alltrue([
            for other in values(config.publishers) : entry.public_admission == other.public_admission
            if entry.role_arn == other.role_arn || entry.role_id == other.role_id
          ])
        ]
      ]))
      error_message = "All deployments that share a publisher role must agree on public admission. Use a distinct role for private-only deployments."
    }
    precondition {
      condition     = length(setsubtract(keys(local.public_operators), local.release_projects)) == 0
      error_message = "An operator can use the public API only for a project with an enrolled release."
    }
    precondition {
      condition = alltrue(flatten([for operators in values(local.public_operators) : [
        for operator in operators : length(setintersection(operator.roles, ["reader", "issuer", "canceller"])) > 0
      ]]))
      error_message = "An operator on the public API needs the role reader, issuer or canceller."
    }
  }
}

resource "aws_api_gateway_resource" "public_v1" {
  count       = local.public_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_rest_api.public[0].root_resource_id
  path_part   = "v1"
}

resource "aws_api_gateway_resource" "public_projects" {
  count       = local.public_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_resource.public_v1[0].id
  path_part   = "projects"
}

resource "aws_api_gateway_resource" "public_project" {
  for_each    = local.public_projects
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_resource.public_projects[0].id
  path_part   = each.key
}

resource "aws_api_gateway_resource" "public_operations" {
  for_each    = aws_api_gateway_resource.public_project
  rest_api_id = each.value.rest_api_id
  parent_id   = each.value.id
  path_part   = "operations"
}

resource "aws_api_gateway_resource" "public_operation" {
  for_each    = local.public_release_projects
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_resource.public_operations[each.key].id
  path_part   = "{operation}"
}

resource "aws_api_gateway_resource" "public_operation_action" {
  for_each    = { for key, route in local.public_releases : key => route if route.path != "" }
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_resource.public_operation[each.value.project].id
  path_part   = each.value.action
}

resource "aws_api_gateway_method" "public_release" {
  for_each           = local.public_releases
  rest_api_id        = aws_api_gateway_rest_api.public[0].id
  resource_id        = each.value.path == "" ? aws_api_gateway_resource.public_operation[each.value.project].id : aws_api_gateway_resource.public_operation_action[each.key].id
  http_method        = each.value.method
  authorization      = "AWS_IAM"
  request_parameters = { "method.request.path.operation" = true }
}

resource "aws_api_gateway_integration" "public_release" {
  for_each                = aws_api_gateway_method.public_release
  rest_api_id             = each.value.rest_api_id
  resource_id             = each.value.resource_id
  http_method             = each.value.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.proxy.invoke_arn
}

resource "aws_lambda_permission" "public_release" {
  for_each       = local.public_releases
  statement_id   = "BeaconPublicRelease-${sha256(each.key)}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.proxy.function_name
  principal      = "apigateway.amazonaws.com"
  source_account = local.account
  source_arn     = each.value.arn
}

resource "aws_api_gateway_method" "public_submit" {
  for_each      = { for project, resource in aws_api_gateway_resource.public_operations : project => resource if contains(keys(local.public_publisher_principals), project) }
  rest_api_id   = each.value.rest_api_id
  resource_id   = each.value.id
  http_method   = "POST"
  authorization = "AWS_IAM"
}

resource "aws_api_gateway_integration" "public_submit" {
  for_each                = aws_api_gateway_method.public_submit
  rest_api_id             = each.value.rest_api_id
  resource_id             = each.value.resource_id
  http_method             = each.value.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.proxy.invoke_arn
}

resource "aws_lambda_permission" "public_submit" {
  for_each       = local.public_publisher_routes
  statement_id   = "BeaconPublicSubmit-${sha256(each.key)}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.proxy.function_name
  principal      = "apigateway.amazonaws.com"
  source_account = local.account
  source_arn     = each.value
}

resource "aws_api_gateway_deployment" "public" {
  count       = local.public_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  triggers = {
    configuration = sha256(jsonencode(merge({
      methods = aws_api_gateway_method.public_submit
      routes  = aws_api_gateway_integration.public_submit
      policy  = aws_api_gateway_rest_api_policy.public[0].policy
      }, { for name, value in {
        release_methods = aws_api_gateway_method.public_release
        release_routes  = aws_api_gateway_integration.public_release
    } : name => value if length(value) > 0 })))
  }
  depends_on = [aws_lambda_permission.public_submit, aws_lambda_permission.public_release]
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "public" {
  count         = local.public_enabled ? 1 : 0
  rest_api_id   = aws_api_gateway_rest_api.public[0].id
  deployment_id = aws_api_gateway_deployment.public[0].id
  stage_name    = local.stage
}

output "public_beacon_api" {
  description = "Optional public Beacon entry point, for CI publisher enrollment and for operators who look after releases."
  value = local.public_enabled ? {
    execution_arn = aws_api_gateway_rest_api.public[0].execution_arn
    stage         = aws_api_gateway_stage.public[0].stage_name
    url           = aws_api_gateway_stage.public[0].invoke_url
  } : null
}
