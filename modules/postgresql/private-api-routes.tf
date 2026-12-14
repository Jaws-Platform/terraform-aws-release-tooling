locals {
  private_operations_path = "/v1/projects/{project}/operations"
  private_operation_path  = "${local.private_operations_path}/{operation}"
  private_operation_actions = {
    events   = "GET"
    approval = "POST"
    cancel   = "POST"
    retry    = "POST"
    claim    = "POST"
    report   = "POST"
  }
  private_routes = merge({
    list = {
      path = local.private_operations_path, method = "GET", resource = aws_api_gateway_resource.private_operations.id
    }
    submit = {
      path = local.private_operations_path, method = "POST", resource = aws_api_gateway_resource.private_operations.id
    }
    read = {
      path = local.private_operation_path, method = "GET", resource = aws_api_gateway_resource.private_operation.id
    }
    }, {
    for action, method in local.private_operation_actions : action => {
      path     = "${local.private_operation_path}/${action}"
      method   = method
      resource = aws_api_gateway_resource.private_operation_action[action].id
    }
    }, {
    for action, resource in aws_api_gateway_resource.private_canary_action : "canary-${action}" => {
      path     = "${local.private_operation_path}/canary/${action}"
      method   = "POST"
      resource = resource.id
    }
  })
}

resource "aws_api_gateway_resource" "private_v1" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_rest_api.beacon.root_resource_id
  path_part   = "v1"
}

resource "aws_api_gateway_resource" "private_projects" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_v1.id
  path_part   = "projects"
}

resource "aws_api_gateway_resource" "private_project" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_projects.id
  path_part   = "{project}"
}

resource "aws_api_gateway_resource" "private_operations" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_project.id
  path_part   = "operations"
}

resource "aws_api_gateway_resource" "private_operation" {
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_operations.id
  path_part   = "{operation}"
}

resource "aws_api_gateway_resource" "private_operation_action" {
  for_each    = local.private_operation_actions
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_operation.id
  path_part   = each.key
}

resource "aws_api_gateway_resource" "private_canary" {
  count       = var.canary == null ? 0 : 1
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_operation.id
  path_part   = "canary"
}

resource "aws_api_gateway_resource" "private_canary_action" {
  for_each    = var.canary == null ? toset([]) : toset(["wake", "claim", "report"])
  rest_api_id = aws_api_gateway_rest_api.beacon.id
  parent_id   = aws_api_gateway_resource.private_canary[0].id
  path_part   = each.key
}

resource "aws_api_gateway_method" "private" {
  for_each      = local.private_routes
  rest_api_id   = aws_api_gateway_rest_api.beacon.id
  resource_id   = each.value.resource
  http_method   = each.value.method
  authorization = "AWS_IAM"
  request_parameters = {
    for parameter in regexall("\\{([^}]+)\\}", each.value.path) : "method.request.path.${parameter[0]}" => true
  }
}

resource "aws_api_gateway_integration" "private" {
  for_each                = aws_api_gateway_method.private
  rest_api_id             = each.value.rest_api_id
  resource_id             = each.value.resource_id
  http_method             = each.value.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.proxy.invoke_arn
}

resource "aws_lambda_permission" "private" {
  for_each       = local.private_routes
  statement_id   = "BeaconPrivateRoute-${each.key}"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.proxy.function_name
  principal      = "apigateway.amazonaws.com"
  source_account = local.account
  # The gateway matches an explicit route. Allow dynamic path segments at the
  # invocation layer while the API and Beacon check the signed project identity.
  source_arn = "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/${each.value.method}${replace(each.value.path, "/[{][^}]+[}]/", "*")}"
}
