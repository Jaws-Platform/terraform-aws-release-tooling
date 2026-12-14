terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.73.0"
    }
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account        = data.aws_caller_identity.current.account_id
  region         = data.aws_region.current.region
  repository_arn = "arn:aws:ecr:${local.region}:${local.account}:repository/${var.repository_name}"
  beacon_routes = [for route in ["POST/v1/projects/${var.project}/operations", "GET/v1/projects/${var.project}/operations/*"] :
    "${var.beacon_api.execution_arn}/${var.beacon_api.stage}/${route}"
  ]
  oidc_issuer = "token.actions.githubusercontent.com"
}

resource "aws_ecr_repository" "entry" {
  count                = var.create_repository ? 1 : 0
  name                 = var.repository_name
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  encryption_configuration {
    encryption_type = "AES256"
  }
  image_scanning_configuration {
    scan_on_push = true
  }
  lifecycle {
    prevent_destroy = true
  }
}

data "aws_ecr_repository" "entry" {
  count = var.create_repository ? 0 : 1
  name  = var.repository_name

  lifecycle {
    postcondition {
      condition     = self.image_tag_mutability == "IMMUTABLE"
      error_message = "The enrolled first-stage ECR repository must use immutable tags."
    }
  }
}

locals {
  repository_url = var.create_repository ? aws_ecr_repository.entry[0].repository_url : data.aws_ecr_repository.entry[0].repository_url
}

resource "aws_iam_role" "publisher" {
  name = var.role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = var.oidc_provider_arn }
      Condition = {
        StringEquals = {
          "${local.oidc_issuer}:aud" = "sts.amazonaws.com"
          "${local.oidc_issuer}:sub" = var.oidc_subject
        }
      }
    }]
  })

  lifecycle {
    precondition {
      condition = (
        local.account == var.account_id && local.region == var.region &&
        var.oidc_provider_arn == "arn:aws:iam::${local.account}:oidc-provider/${local.oidc_issuer}"
      )
      error_message = "Use the enrolled entry account and Region, with its exact GitHub OIDC provider."
    }
  }
}

resource "aws_iam_role_policy" "publisher" {
  name = "publish-enrolled-image"
  role = aws_iam_role.publisher.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*",
      Condition = { StringEquals = { "aws:RequestedRegion" = local.region } } },
      {
        Effect = "Allow"
        Action = [
          "ecr:DescribeRepositories", "ecr:DescribeImages", "ecr:BatchCheckLayerAvailability",
          "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage",
        ]
        Resource = local.repository_arn
      },
      { Effect = "Allow", Action = "execute-api:Invoke", Resource = local.beacon_routes },
    ]
  })
}

output "ci_binding" {
  value = {
    project         = var.project
    deployment      = var.deployment
    policy_revision = var.policy_revision
    repository      = local.repository_url
    publisher_role  = aws_iam_role.publisher.arn
    beacon_url      = "https://${split(":", var.beacon_api.execution_arn)[5]}.execute-api.${split(":", var.beacon_api.execution_arn)[3]}.amazonaws.com/${var.beacon_api.stage}"
  }
}

output "beacon_publisher" {
  value = {
    role_id           = aws_iam_role.publisher.unique_id
    role_arn          = aws_iam_role.publisher.arn
    source_repository = local.repository_url
    policy_revision   = var.policy_revision
  }
}
