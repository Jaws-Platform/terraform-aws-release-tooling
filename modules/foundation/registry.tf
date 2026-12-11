resource "aws_ecr_repository" "worker" {
  count = var.create_worker_repository ? 1 : 0

  name                 = var.worker_repository_name
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false
  tags                 = var.tags

  encryption_configuration {
    encryption_type = "AES256"
  }

  image_scanning_configuration {
    scan_on_push = true
  }

  depends_on = [
    data.aws_caller_identity.current,
    data.aws_partition.current,
    data.aws_region.current,
    data.aws_route_table.effective,
    data.aws_security_group.existing,
  ]

  lifecycle {
    prevent_destroy = true
  }
}

data "aws_ecr_repository" "worker" {
  count = var.create_worker_repository ? 0 : 1

  name        = var.worker_repository_name
  registry_id = var.account_id

  lifecycle {
    postcondition {
      condition = (
        self.repository_url == "${var.account_id}.dkr.ecr.${var.region}.amazonaws.com/${var.worker_repository_name}" &&
        self.registry_id == var.account_id &&
        self.image_tag_mutability == "IMMUTABLE"
      )
      error_message = "An existing worker mirror must be an immutable private ECR repository in the Tooling account and Region."
    }
  }
}
