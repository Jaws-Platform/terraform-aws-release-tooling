locals {
  public_publisher_principals = {
    for project, config in var.projects : project => distinct([
      for publisher in values(config.publishers) : publisher.role_arn if publisher.public_admission
    ]) if anytrue([for publisher in values(config.publishers) : publisher.public_admission])
  }
  public_admission_enabled = length(local.public_publisher_principals) > 0
  public_publisher_routes = {
    for project in keys(local.public_publisher_principals) :
    project => "${aws_api_gateway_rest_api.public[0].execution_arn}/${local.stage}/POST/v1/projects/${project}/operations"
  }
}

resource "aws_api_gateway_rest_api" "public" {
  count = local.public_admission_enabled ? 1 : 0
  name  = "${var.installation}-beacon-public"

  endpoint_configuration { types = ["REGIONAL"] }
}

resource "aws_api_gateway_rest_api_policy" "public" {
  count       = local.public_admission_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = flatten([for project, principals in local.public_publisher_principals : [
      { Effect = "Allow", Principal = { AWS = principals }, Action = "execute-api:Invoke", Resource = local.public_publisher_routes[project] },
      { Effect = "Deny", Principal = "*", Action = "execute-api:Invoke", Resource = local.public_publisher_routes[project],
      Condition = { ArnNotEquals = { "aws:PrincipalArn" = principals } } },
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
  }
}

resource "aws_api_gateway_resource" "public_v1" {
  count       = local.public_admission_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_rest_api.public[0].root_resource_id
  path_part   = "v1"
}

resource "aws_api_gateway_resource" "public_projects" {
  count       = local.public_admission_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  parent_id   = aws_api_gateway_resource.public_v1[0].id
  path_part   = "projects"
}

resource "aws_api_gateway_resource" "public_project" {
  for_each    = local.public_publisher_principals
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

resource "aws_api_gateway_method" "public_submit" {
  for_each      = aws_api_gateway_resource.public_operations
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
  count       = local.public_admission_enabled ? 1 : 0
  rest_api_id = aws_api_gateway_rest_api.public[0].id
  triggers = {
    configuration = sha256(jsonencode({
      methods = aws_api_gateway_method.public_submit
      routes  = aws_api_gateway_integration.public_submit
      policy  = aws_api_gateway_rest_api_policy.public[0].policy
    }))
  }
  depends_on = [aws_lambda_permission.public_submit]
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "public" {
  count         = local.public_admission_enabled ? 1 : 0
  rest_api_id   = aws_api_gateway_rest_api.public[0].id
  deployment_id = aws_api_gateway_deployment.public[0].id
  stage_name    = local.stage
}

output "public_beacon_api" {
  description = "Optional public Beacon entry point for CI publisher enrollment."
  value = local.public_admission_enabled ? {
    execution_arn = aws_api_gateway_rest_api.public[0].execution_arn
    stage         = aws_api_gateway_stage.public[0].stage_name
    url           = aws_api_gateway_stage.public[0].invoke_url
  } : null
}
