output "release_table_name" {
  description = "DynamoDB table containing release state."
  value       = aws_dynamodb_table.releases.name
}

output "release_table_arn" {
  description = "ARN of the release state table."
  value       = local.table_arn
}

output "worker_function_arns" {
  description = "Function ARNs by release or qualification project."
  value       = local.worker_arns
}

output "beacon_cluster_name" {
  description = "Name of the ECS cluster hosting Beacon."
  value       = aws_ecs_cluster.tooling.name
}

output "beacon_service_name" {
  description = "Name of the ECS service running Beacon."
  value       = aws_ecs_service.beacon.name
}

output "qualification" {
  description = "Identifiers for the optional isolated wake check and its receipts."
  value = var.qualification == null ? null : one([
    for project, qualification in local.qualification : {
      project_name     = project
      function_arn     = local.worker_arns[project]
      queue_url        = aws_sqs_queue.qualification[project].url
      queue_arn        = aws_sqs_queue.qualification[project].arn
      trail_arn        = local.trail_arns[project]
      audit_bucket     = qualification.audit_bucket_name
      audit_prefix     = "${qualification.audit_prefix}/AWSLogs/${var.tooling_account}/"
      beacon_log_group = local.beacon_log_group
      worker_log_group = local.worker_log_groups[project]
    }
  ])
}
