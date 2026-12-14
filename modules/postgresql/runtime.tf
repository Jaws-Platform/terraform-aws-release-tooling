locals {
  task_trust = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ecs-tasks.amazonaws.com" },
    Condition = { StringEquals = { "aws:SourceAccount" = local.account }, ArnLike = { "aws:SourceArn" = "arn:aws:ecs:${local.region}:${local.account}:*" } } }]
  })
  log_options = {
    "awslogs-group"         = aws_cloudwatch_log_group.task.name
    "awslogs-region"        = local.region
    "awslogs-stream-prefix" = "beacon"
  }
  registry_repositories = compact([for image in [var.images.beacon, var.images.postgres] : try(
    "arn:aws:ecr:${local.region}:${local.account}:repository/${regex("^[^/]+/(.+)@sha256:", image)[0]}", "")
  ])
  ssm_wake_versions  = sort([for route in values(local.ssm_active) : route.worker_arn])
  step_wake_versions = concat(local.ssm_wake_versions, sort(values(local.release_worker_arns)))
  wake_versions      = concat(local.canary_armed ? [local.canary_worker_version_arn] : [], local.step_wake_versions)
  database_environment = {
    BEACON_ACCOUNT            = local.account
    BEACON_INSTALLATION       = var.installation
    BEACON_FENCE_BUCKET       = var.storage.fence_bucket
    BEACON_BACKUP_BUCKET      = var.storage.backup_bucket
    BEACON_STORAGE_MODE       = "reopen"
    BEACON_POSTGRES_SYSTEM_ID = var.storage.postgres_system_id
  }
}

resource "aws_ecs_cluster" "beacon" {
  name = var.installation
}

resource "aws_cloudwatch_log_group" "task" {
  name              = "/aws/ecs/${var.installation}"
  retention_in_days = 14
}

resource "aws_service_discovery_service" "beacon" {
  name = "${var.installation}-beacon"
  dns_config {
    namespace_id = var.network.discovery_namespace_id
    dns_records {
      ttl  = 15
      type = "A"
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${var.installation}-task-execution"
  assume_role_policy = local.task_trust
}

resource "aws_iam_role_policy" "execution" {
  role = aws_iam_role.execution.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"], Resource = local.registry_repositories },
      { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = [var.secrets.server_pem_arn, var.secrets.database_url_arn] },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.task.arn}:*" },
    ]
  })
}

resource "aws_iam_role" "task" {
  name               = "${var.installation}-beacon-task"
  assume_role_policy = local.task_trust
}

resource "aws_iam_role_policy" "storage" {
  role = aws_iam_role.task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      jsondecode(length(local.step_wake_versions) > 0 ? jsonencode([
        { Effect = "Deny", Action = "lambda:InvokeFunction", NotResource = local.wake_versions },
        { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = local.wake_versions },
        ]) : local.canary_armed ? jsonencode([
        { Effect = "Deny", Action = "lambda:InvokeFunction", NotResource = local.canary_worker_version_arn },
        { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = local.canary_worker_version_arn },
      ]) : jsonencode([{ Effect = "Deny", Action = "lambda:InvokeFunction", Resource = "*" }])),
      jsondecode(local.canary_armed ? jsonencode([
        { Effect = "Allow", Action = "kms:Verify", Resource = var.canary.issuer_key_arn },
        { Effect = "Allow", Action = "s3:PutObject", Resource = [
          "arn:aws:s3:::${var.canary.marker_bucket}/beacon-canary/${var.canary.run_id}/wake.json",
          "arn:aws:s3:::${var.canary.marker_bucket}/beacon-canary/${var.canary.run_id}/claim.json",
        ], Condition = { StringEquals = { "s3:if-none-match" = "*" } } },
        ]) : "[]"), [
        { Effect = "Allow", Action = ["s3files:CreateMountSession", "s3files:ClientMount", "s3files:ClientWrite"],
        Resource = var.storage.filesystem_arn, Condition = { ArnEquals = { "s3files:AccessPointArn" = var.storage.access_point_arn } } },
        { Effect = "Allow", Action = "s3:ListBucket", Resource = "arn:aws:s3:::${var.storage.linked_bucket}" },
        { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "arn:aws:s3:::${var.storage.linked_bucket}/*" },
        { Effect = "Deny", Action = ["s3:PutObject*", "s3:DeleteObject*"], Resource = "arn:aws:s3:::${var.storage.linked_bucket}/*" },
        { Effect = "Allow", Action = "s3:GetObject", Resource = "arn:aws:s3:::${var.storage.backup_bucket}/${var.installation}/wal/*" },
        { Effect = "Allow", Action = "s3:PutObject", Resource = [
          "arn:aws:s3:::${var.storage.fence_bucket}/${var.installation}/writer.json",
          "arn:aws:s3:::${var.storage.backup_bucket}/${var.installation}/wal/*"
        ], Condition = { StringEquals = { "s3:if-none-match" = "*" } } },
    ])
  })
}

resource "aws_ecs_task_definition" "beacon" {
  # A changed enrollment publishes another Worker version. If that is not the one
  # named in releases.worker_versions, the Worker's postcondition fails while
  # applying, and Beacon must not get the new enrollment beside the old version.
  depends_on = [aws_lambda_function.release_worker]

  family                   = var.installation
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 1024
  task_role_arn            = aws_iam_role.task.arn
  execution_role_arn       = aws_iam_role.execution.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  volume {
    name = "postgres"
    s3files_volume_configuration {
      file_system_arn  = var.storage.filesystem_arn
      access_point_arn = var.storage.access_point_arn
    }
  }

  container_definitions = jsonencode([
    {
      name             = "postgres"
      image            = var.images.postgres
      essential        = true
      user             = "999:999"
      stopTimeout      = 120
      mountPoints      = [{ sourceVolume = "postgres", containerPath = "/database", readOnly = false }]
      environment      = [for key, value in local.database_environment : { name = key, value = value }]
      healthCheck      = { command = ["CMD", "pg_isready", "-q", "-h", "127.0.0.1", "-U", "beacon_runtime"], interval = 10, retries = 3, startPeriod = 90, timeout = 3 }
      logConfiguration = { logDriver = "awslogs", options = local.log_options }
    },
    {
      name         = "beacon"
      image        = var.images.beacon
      essential    = true
      user         = "10001:10001"
      portMappings = [{ containerPort = 8443, protocol = "tcp" }]
      dependsOn    = [{ containerName = "postgres", condition = "HEALTHY" }]
      healthCheck  = { command = ["CMD", "python", "-c", "import socket; socket.create_connection(('127.0.0.1', 8443), 2).close()"], interval = 15, retries = 3, startPeriod = 30, timeout = 3 }
      environment = [for key, value in merge({
        BEACON_MODE              = "private-api-paused"
        BEACON_DISPATCH_ENABLED  = "false"
        BEACON_PROXY_CA          = var.secrets.proxy_ca_pem
        BEACON_PROXY_FINGERPRINT = var.secrets.proxy_fingerprint
        BEACON_PROJECT_GRANTS    = jsonencode(local.grants)
        }, length(local.ci_publishers) == 0 ? {} : {
        BEACON_CI_PUBLISHERS = jsonencode(local.ci_publishers)
        }, length(local.ssm_active) == 0 ? {} : {
        AWS_DEFAULT_REGION = local.region
        BEACON_SSM_ROUTES  = jsonencode(local.ssm_active)
        }, length(local.beacon_releases) == 0 ? {} : {
        AWS_DEFAULT_REGION = local.region
        BEACON_RELEASES    = jsonencode(local.beacon_releases)
        }, local.canary_bound ? {
        BEACON_ACCOUNT = local.account
        BEACON_CANARY_CONFIG = jsonencode({
          project        = var.canary.project
          run_id         = var.canary.run_id
          request_id     = var.canary.request_id
          worker_arn     = local.canary_worker_version_arn
          function_arn   = var.canary.function_arn
          alias          = var.canary.alias
          issuer_key_arn = var.canary.issuer_key_arn
          fence_bucket   = var.canary.marker_bucket
        })
      } : {}) : { name = key, value = value }]
      secrets = [
        { name = "BEACON_SERVER_PEM", valueFrom = var.secrets.server_pem_arn },
        { name = "BEACON_DATABASE_URL", valueFrom = var.secrets.database_url_arn },
      ]
      logConfiguration = { logDriver = "awslogs", options = local.log_options }
    },
  ])

  lifecycle {
    precondition {
      condition     = alltrue([for image in values(var.images) : startswith(image, "${local.account}.dkr.ecr.${local.region}.amazonaws.com/")])
      error_message = "Pin all images in private ECR in this Tooling account and region."
    }
  }
}

resource "aws_ecs_service" "beacon" {
  name                               = var.installation
  cluster                            = aws_ecs_cluster.beacon.arn
  task_definition                    = aws_ecs_task_definition.beacon.arn
  desired_count                      = var.runtime_count
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100
  launch_type                        = "FARGATE"
  network_configuration {
    subnets          = var.network.subnets
    security_groups  = [aws_security_group.origin.id, var.network.egress_security_group]
    assign_public_ip = false
  }
  service_registries {
    registry_arn = aws_service_discovery_service.beacon.arn
  }
  depends_on = [aws_iam_role_policy.execution, aws_iam_role_policy.storage]
}
