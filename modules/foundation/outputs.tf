output "network_mode" {
  description = "Selected ownership mode for Beacon networking."
  value       = local.managed == null ? "existing" : "managed"
}

output "vpc_id" {
  description = "ID of the VPC selected for Beacon."
  value       = local.managed == null ? local.existing.vpc_id : aws_vpc.tooling[0].id
}

output "subnet_ids" {
  description = "IDs of the private subnets available to Beacon."
  value       = local.managed == null ? sort(tolist(local.existing_subnet_ids)) : [aws_subnet.private[0].id]

  depends_on = [aws_route.private_default, aws_route_table_association.private, aws_vpc_endpoint.dynamodb, data.aws_route_table.effective]
}

output "security_group_ids" {
  description = "IDs of the security groups available to the Beacon task."
  value       = local.managed == null ? sort(tolist(local.existing_security_groups)) : [aws_security_group.beacon[0].id]

  depends_on = [aws_vpc_security_group_egress_rule.beacon_https, data.aws_security_group.existing]
}

output "worker_repository_arn" {
  description = "Exact private mirror repository ARN for IAM policy scoping."
  value       = var.create_worker_repository ? aws_ecr_repository.worker[0].arn : data.aws_ecr_repository.worker[0].arn
}

output "worker_repository_url" {
  description = "Private mirror repository URL before any tag or digest has been added."
  value       = var.create_worker_repository ? aws_ecr_repository.worker[0].repository_url : data.aws_ecr_repository.worker[0].repository_url
}

output "qualification_required" {
  description = "Foundation evidence requires a functional Beacon cold start and worker wake."
  value       = true
}
