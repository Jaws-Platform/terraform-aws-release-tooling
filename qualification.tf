locals {
  qualification = var.qualification == null ? {} : {
    (var.qualification.project_name) = var.qualification
  }

  region_arn       = "arn:${local.partition}"
  scoped_region    = "${var.region}:${var.tooling_account}"
  beacon_log_group = "/aws/ecs/${var.service_name}"
  worker_log_groups = {
    for key, qualification in local.qualification : key => "/aws/lambda/${qualification.function_name}"
  }
  trail_arns = {
    for key, qualification in local.qualification :
    key => "${local.region_arn}:cloudtrail:${local.scoped_region}:trail/${qualification.trail_name}"
  }
}

resource "aws_cloudwatch_log_group" "qualification_beacon" {
  count             = var.qualification == null ? 0 : 1
  name              = local.beacon_log_group
  retention_in_days = 30
}

resource "aws_cloudwatch_log_group" "qualification_worker" {
  for_each          = local.qualification
  name              = local.worker_log_groups[each.key]
  retention_in_days = 30
}

resource "aws_sqs_queue" "qualification" {
  for_each                  = local.qualification
  name                      = each.value.queue_name
  sqs_managed_sse_enabled   = true
  message_retention_seconds = 7 * 24 * 60 * 60
}

resource "aws_iam_role_policy" "qualification_beacon_logs" {
  count = var.qualification == null ? 0 : 1
  role  = aws_iam_role.task_execution.id
  name  = "write-beacon-logs"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${local.region_arn}:logs:${local.scoped_region}:log-group:${aws_cloudwatch_log_group.qualification_beacon[0].name}:log-stream:*"
    }]
  })
}

resource "aws_iam_role_policy" "qualification_worker" {
  for_each = local.qualification
  role     = aws_iam_role.worker[each.key].id
  name     = "run-isolated-qualification"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "dynamodb:UpdateItem"
        Resource = local.table_arn
        Condition = {
          "ForAllValues:StringEquals" = {
            "dynamodb:LeadingKeys" = [each.key]
            "dynamodb:Attributes"  = ["project", "release_id", "version", "current_attempt", "progress", "next_check_at"]
          }
          StringEqualsIfExists = { "dynamodb:ReturnValues" = "NONE" }
          Null                 = { "dynamodb:LeadingKeys" = "false", "dynamodb:Attributes" = "false" }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = "${local.region_arn}:ecr:${var.region}:${var.tooling_account}:repository/${local.worker_private_ecr.repository}"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${local.region_arn}:logs:${local.scoped_region}:log-group:${aws_cloudwatch_log_group.qualification_worker[each.key].name}:log-stream:*"
      },
      {
        Effect   = "Allow"
        Action   = "sqs:SendMessage"
        Resource = "${local.region_arn}:sqs:${local.scoped_region}:${aws_sqs_queue.qualification[each.key].name}"
      }
    ]
  })
}

resource "aws_lambda_function_event_invoke_config" "qualification" {
  for_each      = local.qualification
  function_name = aws_lambda_function.worker[each.key].function_name
  destination_config {
    on_success {
      destination = aws_sqs_queue.qualification[each.key].arn
    }
  }
  depends_on = [aws_iam_role_policy.qualification_worker]
}

resource "aws_s3_bucket" "qualification_audit" {
  for_each         = local.qualification
  bucket           = each.value.audit_bucket_name
  bucket_namespace = "account-regional"
  force_destroy    = false
}

resource "aws_s3_bucket_public_access_block" "qualification_audit" {
  for_each                = local.qualification
  bucket                  = aws_s3_bucket.qualification_audit[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "qualification_audit" {
  for_each = local.qualification
  bucket   = aws_s3_bucket.qualification_audit[each.key].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "qualification_audit" {
  for_each = local.qualification
  bucket   = aws_s3_bucket.qualification_audit[each.key].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "qualification_audit" {
  for_each = local.qualification
  bucket   = aws_s3_bucket.qualification_audit[each.key].id
  rule {
    id     = "expire-qualification-audit"
    status = "Enabled"
    filter {
      prefix = "${each.value.audit_prefix}/AWSLogs/${var.tooling_account}/"
    }
    expiration {
      days = 90
    }
  }
}

resource "aws_s3_bucket_policy" "qualification_audit" {
  for_each = local.qualification
  bucket   = aws_s3_bucket.qualification_audit[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          "arn:${local.partition}:s3:::${each.value.audit_bucket_name}",
          "arn:${local.partition}:s3:::${each.value.audit_bucket_name}/*",
        ]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = "arn:${local.partition}:s3:::${each.value.audit_bucket_name}"
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arns[each.key] } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "arn:${local.partition}:s3:::${each.value.audit_bucket_name}/${each.value.audit_prefix}/AWSLogs/${var.tooling_account}/*"
        Condition = {
          StringEquals = {
            "aws:SourceArn" = local.trail_arns[each.key]
            "s3:x-amz-acl"  = "bucket-owner-full-control"
          }
        }
      }
    ]
  })
  depends_on = [
    aws_s3_bucket_public_access_block.qualification_audit,
    aws_s3_bucket_ownership_controls.qualification_audit,
    aws_s3_bucket_server_side_encryption_configuration.qualification_audit,
  ]
}

resource "aws_cloudtrail" "qualification" {
  for_each                      = local.qualification
  name                          = each.value.trail_name
  s3_bucket_name                = aws_s3_bucket.qualification_audit[each.key].id
  s3_key_prefix                 = each.value.audit_prefix
  enable_logging                = false
  enable_log_file_validation    = true
  include_global_service_events = false
  is_multi_region_trail         = false
  is_organization_trail         = false
  lifecycle {
    # The pinned provider starts logging before installing custom selectors on
    # create. The caller verifies the installed selectors before starting it.
    ignore_changes = [enable_logging]
  }
  advanced_event_selector {
    name = "qualification-worker-invokes"
    field_selector {
      field  = "eventCategory"
      equals = ["Data"]
    }
    field_selector {
      field  = "eventName"
      equals = ["Invoke"]
    }
    field_selector {
      field  = "resources.type"
      equals = ["AWS::Lambda::Function"]
    }
    field_selector {
      field  = "resources.ARN"
      equals = [local.worker_arns[each.key]]
    }
  }
  depends_on = [aws_s3_bucket_policy.qualification_audit]
}
