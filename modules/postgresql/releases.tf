# Releases that Beacon takes through the stages of their pipeline. Each
# deployment has a Worker function of its own, because Beacon wakes one exact
# version for each. They share the project's one Worker role.
locals {
  release_enrollment = jsondecode(var.releases == null ? "{}" : var.releases.enrollment)
  release_versions   = merge(flatten([for project, versions in try(var.releases.worker_versions, {}) : { for deployment, version in versions : "${project}/${deployment}" => version }])...)
  releases = merge(flatten([for project, deployments in local.release_enrollment : [for deployment, entry in deployments : {
    "${project}/${deployment}" = {
      project    = project
      deployment = deployment
      beacon     = entry.beacon
      worker     = entry.worker_enrollment
      stages     = jsondecode(entry.worker_enrollment).stages
    }
  } if contains(keys(var.projects), project)]])...)
  release_names    = { for key in keys(local.releases) : key => "${var.installation}-release-${substr(sha256(key), 0, 12)}" }
  release_projects = toset([for release in values(local.releases) : release.project])

  # A release is active when its Worker's version is named. Until then the
  # Worker has no concurrency and no authority, and Beacon does not know it.
  release_worker_arns = {
    for key, version in local.release_versions :
    key => "arn:aws:lambda:${local.region}:${local.account}:function:${local.release_names[key]}:${version}" if contains(keys(local.releases), key)
  }
  release_roles = {
    for project in local.release_projects : project => sort(distinct(flatten([
      for key in keys(local.release_worker_arns) : [
        for stage in local.releases[key].stages : "arn:aws:iam::${stage.account}:${stage.role}"
      ] if local.releases[key].project == project
    ])))
  }
  active_release_projects = toset([for project, roles in local.release_roles : project if length(roles) > 0])
  release_worker_routes = {
    for project in local.active_release_projects : project => [for action in ["claim", "report"] :
      "${aws_api_gateway_rest_api.beacon.execution_arn}/${local.stage}/POST/v1/projects/${project}/operations/*/${action}"
    ]
  }
  beacon_releases = {
    for project in local.active_release_projects : project => {
      for key, worker in local.release_worker_arns :
      local.releases[key].deployment => merge(local.releases[key].beacon, { worker_arn = worker }) if local.releases[key].project == project
    }
  }
}

resource "aws_cloudwatch_log_group" "release_worker" {
  for_each          = local.release_names
  name              = "/aws/lambda/${each.value}"
  retention_in_days = 14
}

resource "aws_lambda_function" "release_worker" {
  for_each      = local.release_names
  function_name = each.value
  role          = aws_iam_role.worker[local.releases[each.key].project].arn
  package_type  = "Image"
  image_uri     = var.images.worker
  architectures = ["arm64"]
  memory_size   = 128
  # A step takes up to 130 seconds, the claim and the report the rest. Beacon
  # gives the step to another claim after 180.
  timeout                        = 150
  publish                        = true
  reserved_concurrent_executions = contains(keys(local.release_worker_arns), each.key) ? 1 : 0
  vpc_config {
    subnet_ids         = var.network.subnets
    security_group_ids = [var.network.egress_security_group]
  }
  environment {
    variables = {
      JAWS_WORKER_MODE        = "private-api-release"
      BEACON_DISPATCH_ENABLED = "false"
      PROJECT                 = local.releases[each.key].project
      BEACON_URL              = aws_api_gateway_stage.beacon.invoke_url
      JAWS_RELEASE_ENROLLMENT = local.releases[each.key].worker
    }
  }
  lifecycle {
    postcondition {
      condition     = try(self.version == local.release_versions[each.key], true)
      error_message = "Activate a release only with the Worker version that was staged and reviewed."
    }
  }
  depends_on = [aws_iam_role_policy.worker, aws_cloudwatch_log_group.release_worker]
}

output "release_worker_versions" {
  description = "The published Worker version of each enrolled deployment. Review it, then name it in releases.worker_versions."
  value = {
    for project in local.release_projects : project => {
      for key, worker in aws_lambda_function.release_worker : local.releases[key].deployment => worker.version if local.releases[key].project == project
    }
  }
}
