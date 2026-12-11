mock_provider "aws" {
  mock_data "aws_partition" { defaults = { partition = "aws" } }
  mock_data "aws_caller_identity" { defaults = { account_id = "111122223333" } }
  mock_data "aws_region" { defaults = { region = "us-west-2" } }
  mock_data "aws_subnet" { defaults = { vpc_id = "vpc-11111111111111111" } }
  mock_data "aws_security_group" { defaults = { vpc_id = "vpc-11111111111111111" } }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::111122223333:role/mock" } }
  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:us-west-2:111122223333:qualification-receipts"
      url = "https://sqs.us-west-2.amazonaws.com/111122223333/qualification-receipts"
    }
  }
}

variables {
  tooling_account          = "111122223333"
  region                   = "us-west-2"
  subnet_ids               = ["subnet-11111111111111111"]
  security_group_ids       = ["sg-11111111111111111"]
  cluster_name             = "control"
  service_name             = "scheduler"
  table_name               = "release-records"
  task_execution_role_name = "pull-artifacts"
  beacon_role_name         = "schedule-releases"
  beacon_image             = "public.ecr.aws/example-vendor/platform/beacon@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  worker_image             = "111122223333.dkr.ecr.us-west-2.amazonaws.com/product/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  qualification = {
    project_name      = "wake-check"
    function_name     = "probe-worker"
    role_name         = "probe-worker-role"
    queue_name        = "qualification-receipts"
    audit_bucket_name = "qualification-audit-111122223333-us-west-2-an"
    trail_name        = "qualification-audit"
    audit_prefix      = "release/qualification"
  }
  permissions_boundaries = {
    task_execution = "arn:aws:iam::111122223333:policy/beacon-execution"
    beacon         = "arn:aws:iam::111122223333:policy/beacon"
    workers        = { wake-check = "arn:aws:iam::111122223333:policy/probe-worker" }
  }
}

run "isolated_qualification" {
  command = plan

  assert {
    condition = (
      toset(keys(aws_lambda_function.worker)) == toset(["wake-check"]) &&
      aws_iam_role.worker["wake-check"].permissions_boundary == var.permissions_boundaries.workers["wake-check"] &&
      aws_iam_role.task_execution.permissions_boundary == var.permissions_boundaries.task_execution &&
      aws_iam_role.beacon.permissions_boundary == var.permissions_boundaries.beacon &&
      aws_lambda_function.worker["wake-check"].memory_size == 256 &&
      aws_lambda_function.worker["wake-check"].timeout == 60 &&
      aws_lambda_function.worker["wake-check"].reserved_concurrent_executions == 1 &&
      one(aws_lambda_function.worker["wake-check"].environment).variables.PROJECT == "wake-check" &&
      output.worker_function_arns["wake-check"] == "arn:aws:lambda:us-west-2:111122223333:function:probe-worker"
    )
    error_message = "Qualification must install the bounded worker and no ordinary release project."
  }

  assert {
    condition = (
      toset(flatten([for statement in jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement :
        try(tolist(statement.Action), [statement.Action])
        ])) == toset([
        "dynamodb:UpdateItem", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
        "logs:CreateLogStream", "logs:PutLogEvents", "sqs:SendMessage",
      ]) &&
      jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[0].Resource ==
      "arn:aws:dynamodb:us-west-2:111122223333:table/release-records" &&
      toset(jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[0].Condition["ForAllValues:StringEquals"]["dynamodb:LeadingKeys"]) ==
      toset(["wake-check"]) &&
      toset(jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[0].Condition["ForAllValues:StringEquals"]["dynamodb:Attributes"]) ==
      toset(["project", "release_id", "version", "current_attempt", "progress", "next_check_at"]) &&
      jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[0].Condition.StringEqualsIfExists["dynamodb:ReturnValues"] ==
      "NONE" &&
      jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[1].Resource ==
      "arn:aws:ecr:us-west-2:111122223333:repository/product/worker" &&
      jsondecode(aws_iam_role_policy.qualification_worker["wake-check"].policy).Statement[3].Resource ==
      "arn:aws:sqs:us-west-2:111122223333:qualification-receipts"
    )
    error_message = "The worker must have only bounded writes and the exact regional image, log, and receipt grants."
  }

  assert {
    condition = (
      aws_sqs_queue.qualification["wake-check"].sqs_managed_sse_enabled &&
      aws_sqs_queue.qualification["wake-check"].message_retention_seconds == 604800 &&
      one(one(aws_lambda_function_event_invoke_config.qualification["wake-check"].destination_config).on_success).destination ==
      "arn:aws:sqs:us-west-2:111122223333:qualification-receipts" &&
      jsondecode(aws_ecs_task_definition.beacon.container_definitions)[0].logConfiguration.options["awslogs-group"] ==
      "/aws/ecs/scheduler" &&
      aws_cloudwatch_log_group.qualification_worker["wake-check"].retention_in_days == 30 &&
      aws_s3_bucket.qualification_audit["wake-check"].bucket_namespace == "account-regional" &&
      aws_s3_bucket_public_access_block.qualification_audit["wake-check"].block_public_policy &&
      !aws_cloudtrail.qualification["wake-check"].enable_logging &&
      aws_cloudtrail.qualification["wake-check"].enable_log_file_validation &&
      { for selector in one(aws_cloudtrail.qualification["wake-check"].advanced_event_selector).field_selector :
        selector.field => toset(selector.equals)
        } == {
        eventCategory    = toset(["Data"])
        eventName        = toset(["Invoke"])
        "resources.type" = toset(["AWS::Lambda::Function"])
        "resources.ARN"  = toset(["arn:aws:lambda:us-west-2:111122223333:function:probe-worker"])
      } &&
      jsondecode(aws_s3_bucket_policy.qualification_audit["wake-check"].policy).Statement[2].Condition.StringEquals["aws:SourceArn"] ==
      "arn:aws:cloudtrail:us-west-2:111122223333:trail/qualification-audit"
    )
    error_message = "The task and invocation evidence must use the private, scoped log destinations and exact CloudTrail selector."
  }
}

run "qualification_keeps_ordinary_workers_read_only" {
  command = plan
  variables {
    projects = {
      forecast = { function_name = "forecast-worker", role_name = "forecast-worker-role" }
    }
  }
  assert {
    condition = (
      length(aws_lambda_function.worker) == 2 &&
      toset(keys(aws_iam_role_policy.qualification_worker)) == toset(["wake-check"]) &&
      toset(jsondecode(aws_iam_role_policy.worker_state["forecast"].policy).Statement[0].Action) ==
      toset(["dynamodb:GetItem", "dynamodb:Query"])
    )
    error_message = "Qualification permissions must apply only to the isolated worker."
  }
}

run "reject_release_project_reusing_qualification_partition" {
  command = plan
  variables {
    projects = {
      wake-check = { function_name = "forecast-worker", role_name = "forecast-worker-role" }
    }
  }
  expect_failures = [aws_ecs_cluster.tooling]
}

run "reject_qualification_without_boundaries" {
  command = plan
  variables {
    permissions_boundaries = {}
  }
  expect_failures = [aws_ecs_cluster.tooling]
}
