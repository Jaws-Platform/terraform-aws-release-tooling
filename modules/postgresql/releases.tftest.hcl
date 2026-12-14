mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "000000000000" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::000000000000:role/fixture", unique_id = "AROAABCDEFGHIJKLMN34" }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      arn        = "arn:aws:lambda:us-east-1:000000000000:function:fixture"
      version    = "7"
      invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:000000000000:function:fixture/invocations"
    }
  }
  mock_resource "aws_api_gateway_rest_api" {
    defaults = { execution_arn = "arn:aws:execute-api:us-east-1:000000000000:fixture" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:us-east-1:000000000000:cluster/fixture" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { arn = "arn:aws:ecs:us-east-1:000000000000:task-definition/fixture:1" }
  }
  mock_resource "aws_service_discovery_service" {
    defaults = { arn = "arn:aws:servicediscovery:us-east-1:000000000000:service/srv-fixture" }
  }
}

variables {
  installation = "synthetic-tooling"
  images = {
    beacon   = "000000000000.dkr.ecr.us-east-1.amazonaws.com/beacon@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    postgres = "000000000000.dkr.ecr.us-east-1.amazonaws.com/postgres@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    worker   = "000000000000.dkr.ecr.us-east-1.amazonaws.com/worker@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  }
  network = {
    vpc_id                 = "vpc-0123456789abcdef0"
    subnets                = ["subnet-0123456789abcdef0"]
    egress_security_group  = "sg-0123456789abcdef0"
    api_endpoint           = "vpce-0123456789abcdef0"
    discovery_namespace_id = "ns-0123456789abcdef0"
    discovery_domain       = "tooling.example.internal"
  }
  storage = {
    filesystem_arn     = "arn:aws:s3files:us-east-1:000000000000:file-system/fs-0123456789abcdef0"
    access_point_arn   = "arn:aws:s3files:us-east-1:000000000000:file-system/fs-0123456789abcdef0/access-point/fsap-0123456789abcdef0"
    postgres_system_id = "6821965899582659734"
    linked_bucket      = "fixture-linked"
    fence_bucket       = "fixture-fence"
    backup_bucket      = "fixture-backup"
  }
  secrets = {
    database_url_arn  = "arn:aws:secretsmanager:us-east-1:000000000000:secret:fixture-db-123456"
    server_pem_arn    = "arn:aws:secretsmanager:us-east-1:000000000000:secret:fixture-server-123456"
    proxy_secret_arn  = "arn:aws:secretsmanager:us-east-1:000000000000:secret:fixture-proxy-123456"
    proxy_ca_pem      = "fixture-ca"
    proxy_fingerprint = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
  }
  proxy_package = {
    bucket        = "fixture-artifacts"
    key           = "beacon/proxy.zip"
    version       = "fixture-version"
    sha256_base64 = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
  }
  projects = {
    orchard = {
      operators = {
        AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader", "issuer", "canceller"] }
      }
      publishers = {
        release = {
          role_id           = "AROAABCDEFGHIJKLMN56"
          role_arn          = "arn:aws:iam::222222222222:role/orchard-publisher"
          source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/orchard"
          policy_revision   = "review-1"
        }
        nightly = {
          role_id           = "AROAABCDEFGHIJKLMN56"
          role_arn          = "arn:aws:iam::222222222222:role/orchard-publisher"
          source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/orchard-nightly"
          policy_revision   = "review-1"
        }
      }
    }
    weather = {
      operators = {
        AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader"] }
      }
    }
  }
  # Printed by jaws core enrollment.
  releases = { enrollment = file("testdata/enrollment.json") }
}

run "staged_releases_can_do_nothing" {
  command = plan

  assert {
    condition = (
      toset(keys(aws_lambda_function.release_worker)) == toset(["orchard/nightly", "orchard/release"]) &&
      alltrue([for key, worker in aws_lambda_function.release_worker :
        worker.publish && worker.timeout == 150 && worker.reserved_concurrent_executions == 0 &&
        worker.environment[0].variables.JAWS_WORKER_MODE == "private-api-release" && worker.environment[0].variables.PROJECT == "orchard" &&
        worker.environment[0].variables.BEACON_DISPATCH_ENABLED == "false" &&
        startswith(worker.function_name, "synthetic-tooling-release-")
      ]) &&
      length(distinct([for worker in aws_lambda_function.release_worker : worker.function_name])) == 2
    )
    error_message = "Staging publishes one Worker for each deployment, at zero concurrency."
  }
  assert {
    condition = alltrue([for deployment in ["release", "nightly"] :
      aws_lambda_function.release_worker["orchard/${deployment}"].environment[0].variables.JAWS_RELEASE_ENROLLMENT ==
      jsondecode(file("testdata/enrollment.json")).orchard[deployment].worker_enrollment
    ])
    error_message = "Each Worker gets the exact bytes that its digest covers."
  }
  assert {
    condition = (
      !strcontains(aws_iam_role_policy.worker["orchard"].policy, "sts:AssumeRole") &&
      !strcontains(aws_iam_role_policy.worker["orchard"].policy, "/claim") &&
      !strcontains(aws_ecs_task_definition.beacon.container_definitions, "BEACON_RELEASES") &&
      length(local.wake_versions) == 0 && output.release_worker_versions.orchard.release == "7"
    )
    error_message = "A staged Worker has no authority, and Beacon does not know the release."
  }
  assert {
    condition     = aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 0 && aws_lambda_function.worker["orchard"].environment[0].variables.JAWS_WORKER_MODE == "private-api-paused"
    error_message = "The project's earlier Worker stays paused."
  }
  assert {
    condition = alltrue([for project, functions in {
      orchard = [for worker in concat([aws_lambda_function.worker["orchard"]], values(aws_lambda_function.release_worker)) : worker.function_name]
      weather = [aws_lambda_function.worker["weather"].function_name]
      } : jsonencode([
        for entry in jsondecode(aws_iam_role_policy.worker[project].policy).Statement :
        [toset(entry.Action), entry.Resource, toset(entry.Condition.ArnEquals["lambda:SourceFunctionArn"])] if entry.Effect == "Deny" && try(contains(entry.Action, "ec2:CreateNetworkInterface"), false)
        ]) == jsonencode([[
          toset(one([for entry in jsondecode(aws_iam_role_policy.worker[project].policy).Statement : entry.Action if entry.Effect == "Allow" && try(contains(entry.Action, "ec2:CreateNetworkInterface"), false)])),
          "*", toset([for name in functions : "arn:aws:lambda:us-east-1:000000000000:function:${name}"])
      ]])
    ])
    error_message = "Only the Lambda service may use a Worker's network permissions, and the code of none of its functions."
  }
}

run "only_the_reviewed_version_is_active" {
  command = plan
  variables {
    releases = { enrollment = file("testdata/enrollment.json"), worker_versions = { orchard = { release = "7" } } }
  }

  assert {
    condition = (
      aws_lambda_function.release_worker["orchard/release"].reserved_concurrent_executions == 1 &&
      aws_lambda_function.release_worker["orchard/nightly"].reserved_concurrent_executions == 0
    )
    error_message = "Only the deployment with a reviewed version may run."
  }
  assert {
    condition = (
      length(local.wake_versions) == 1 && endswith(local.wake_versions[0], "${aws_lambda_function.release_worker["orchard/release"].function_name}:7") &&
      jsonencode([for entry in jsondecode(aws_iam_role_policy.storage.policy).Statement : [entry.Effect, try(entry.Resource, entry.NotResource)] if entry.Action == "lambda:InvokeFunction"]) ==
      jsonencode([for effect in ["Deny", "Allow"] : [effect, local.wake_versions]])
    )
    error_message = "Beacon may wake that version and no other."
  }
  assert {
    condition = jsondecode(one([
      for item in jsondecode(aws_ecs_task_definition.beacon.container_definitions)[1].environment : item.value if item.name == "BEACON_RELEASES"
      ])) == {
      orchard = { release = merge(jsondecode(file("testdata/enrollment.json")).orchard.release.beacon, { worker_arn = local.wake_versions[0] }) }
    }
    error_message = "Beacon gets its entry with the Worker's version, for the active deployment alone."
  }
  assert {
    condition = anytrue([
      for item in jsondecode(aws_ecs_task_definition.beacon.container_definitions)[1].environment : item.name == "AWS_DEFAULT_REGION" && item.value == "us-east-1"
    ])
    error_message = "Beacon needs its region to check the Worker's ARN."
  }
  assert {
    condition = [for entry in jsondecode(aws_iam_role_policy.worker["orchard"].policy).Statement :
      [entry.Effect, toset(try(entry.Resource, entry.NotResource))] if entry.Action == "sts:AssumeRole"] == [
      for effect in ["Allow", "Deny"] : [effect, toset(["arn:aws:iam::222222222222:role/orchard-release", "arn:aws:iam::333333333333:role/orchard-release"])]
    ]
    error_message = "The Worker may assume the role of each stage and no other."
  }
  assert {
    condition = (
      toset(jsondecode(local.worker_route_documents["orchard"])) == toset([
        for route in ["GET/v1/projects/orchard/operations/*", "POST/v1/projects/orchard/operations/*/claim", "POST/v1/projects/orchard/operations/*/report"] :
        "arn:aws:execute-api:us-east-1:000000000000:fixture/control/${route}"
      ]) &&
      jsondecode(local.worker_route_documents["weather"]) == "arn:aws:execute-api:us-east-1:000000000000:fixture/control/GET/v1/projects/weather/operations/*"
    )
    error_message = "The Worker may claim and report for its own project alone."
  }
  assert {
    condition = alltrue([for effect in ["Allow", "Deny"] : anytrue([
      for entry in jsondecode(aws_api_gateway_rest_api_policy.private.policy).Statement :
      entry.Effect == effect && try(
        toset(effect == "Allow" ? entry.Resource : entry.NotResource) == toset([
          "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/orchard/operations",
          "arn:aws:execute-api:us-east-1:000000000000:fixture/control/GET/v1/projects/orchard/operations/*",
        ]) &&
      contains(effect == "Allow" ? entry.Principal.AWS : entry.Condition.ArnEquals["aws:PrincipalArn"], "arn:aws:iam::222222222222:role/orchard-publisher"), false)
    ])])
    error_message = "CI may submit and read releases, and nothing else."
  }
}

run "both_deployments_can_be_active" {
  command = plan
  variables {
    releases = { enrollment = file("testdata/enrollment.json"), worker_versions = { orchard = { release = "7", nightly = "7" } } }
  }
  assert {
    condition     = length(distinct(local.wake_versions)) == 2 && length(local.beacon_releases.orchard) == 2
    error_message = "Each deployment has a Worker version of its own."
  }
}

run "refuse_another_worker_version" {
  command = plan
  variables {
    releases = { enrollment = file("testdata/enrollment.json"), worker_versions = { orchard = { release = "6" } } }
  }
  expect_failures = [aws_lambda_function.release_worker["orchard/release"]]
}

run "refuse_a_version_for_nothing" {
  command = plan
  variables {
    releases = { enrollment = file("testdata/enrollment.json"), worker_versions = { orchard = { weekly = "7" } } }
  }
  expect_failures = [var.releases]
}

run "refuse_a_digest_of_something_else" {
  command = plan
  variables {
    releases = { enrollment = replace(file("testdata/enrollment.json"), "i-33333333333333333", "i-44444444444444444") }
  }
  expect_failures = [var.releases]
}

run "refuse_what_is_not_an_enrollment" {
  command = plan
  variables { releases = { enrollment = "not json" } }
  expect_failures = [var.releases]
}

run "refuse_a_release_without_its_publisher" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = { AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader"] } }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::222222222222:role/orchard-publisher"
            source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/another"
            policy_revision   = "review-1"
          }
        }
      }
    }
  }
  expect_failures = [aws_api_gateway_rest_api_policy.private]
}

run "refuse_a_project_with_another_route" {
  command = plan
  variables {
    ssm_qualifications = {
      orchard = {
        deployment = "release"
        account_id = "222222222222"
        target = {
          region           = "us-east-1"
          instance_id      = "i-1234567890abcdef0"
          deployment_role  = "arn:aws:iam::222222222222:role/fixture-deploy"
          observe_document = { arn = "arn:aws:ssm:us-east-1:222222222222:document/FixtureObserve", version = "2", sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
          apply_document   = { arn = "arn:aws:ssm:us-east-1:222222222222:document/FixtureApply", version = "3", sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
        }
        smoke_document = { arn = "arn:aws:ssm:us-east-1:222222222222:document/FixtureSmoke", version = "4", sha256 = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" }
      }
    }
  }
  expect_failures = [aws_api_gateway_rest_api_policy.private]
}

run "owners_decide_and_ci_reads_over_the_public_api" {
  command = plan

  override_resource {
    target = aws_api_gateway_rest_api.public[0]
    values = { execution_arn = "arn:aws:execute-api:us-east-1:000000000000:publicfixture" }
  }

  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader", "issuer", "canceller"], public = true }
          AROAABCDEFGHIJKLMN13 = { arn = "arn:aws:iam::000000000000:role/fixture-watcher", roles = ["reader"], public = true }
          AROAABCDEFGHIJKLMN14 = { arn = "arn:aws:iam::000000000000:role/fixture-inside", roles = ["reader", "issuer", "canceller"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::222222222222:role/orchard-hosted"
            source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/orchard"
            policy_revision   = "review-1"
            public_admission  = true
          }
          nightly = {
            role_id           = "AROAABCDEFGHIJKLMN57"
            role_arn          = "arn:aws:iam::222222222222:role/orchard-private"
            source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/orchard-nightly"
            policy_revision   = "review-1"
          }
        }
      }
      weather = {
        operators = { AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader"] } }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN58"
            role_arn          = "arn:aws:iam::222222222222:role/weather-hosted"
            source_repository = "222222222222.dkr.ecr.us-east-1.amazonaws.com/weather"
            policy_revision   = "review-1"
            public_admission  = true
          }
        }
      }
    }
  }

  # Who may call each route, read back from the policy: the Allow and the Deny must name the same roles.
  assert {
    condition = {
      for route in distinct(flatten([for entry in jsondecode(aws_api_gateway_rest_api_policy.public[0].policy).Statement : entry.Resource])) :
      trimprefix(route, "arn:aws:execute-api:us-east-1:000000000000:publicfixture/control/") => jsonencode([
        for entry in jsondecode(aws_api_gateway_rest_api_policy.public[0].policy).Statement :
        [entry.Effect, sort([for role in try(entry.Principal.AWS, entry.Condition.ArnNotEquals["aws:PrincipalArn"]) : split("/", role)[1]])] if contains(flatten([entry.Resource]), route)
      ])
      } == {
      for route, roles in {
        "POST/v1/projects/orchard/operations"            = ["orchard-hosted"]
        "GET/v1/projects/orchard/operations/*"           = ["fixture-owner", "fixture-watcher", "orchard-hosted"]
        "POST/v1/projects/orchard/operations/*/approval" = ["fixture-owner"]
        "POST/v1/projects/orchard/operations/*/cancel"   = ["fixture-owner"]
        "POST/v1/projects/orchard/operations/*/retry"    = ["fixture-owner"]
        "POST/v1/projects/weather/operations"            = ["weather-hosted"]
      } : route => jsonencode([["Allow", roles], ["Deny", roles]])
    }
    error_message = "Each public route names its callers and denies everyone else."
  }
  assert {
    condition     = length(jsondecode(aws_api_gateway_rest_api_policy.public[0].policy).Statement) == 8
    error_message = "Routes with the same callers share their statements, because a policy has room for 8,192 characters."
  }
  assert {
    condition = (
      toset(keys(aws_api_gateway_method.public_submit)) == toset(["orchard", "weather"]) &&
      toset(keys(aws_api_gateway_method.public_release)) == toset(["orchard/approval", "orchard/cancel", "orchard/read", "orchard/retry"]) &&
      alltrue([for key, method in aws_api_gateway_method.public_release : method.authorization == "AWS_IAM" && method.http_method == (endswith(key, "/read") ? "GET" : "POST")]) &&
      toset([for permission in aws_lambda_permission.public_release : permission.source_arn]) == toset([
        for route in ["GET/v1/projects/orchard/operations/*", "POST/v1/projects/orchard/operations/*/approval", "POST/v1/projects/orchard/operations/*/cancel", "POST/v1/projects/orchard/operations/*/retry"] :
        "arn:aws:execute-api:us-east-1:000000000000:publicfixture/control/${route}"
      ])
    )
    error_message = "Only a project with a release gets the routes that read and decide, each with IAM authorization."
  }
}

run "an_owner_without_public_ci" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = { AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader", "issuer", "canceller"], public = true } }
        publishers = {
          for deployment, repository in { release = "orchard", nightly = "orchard-nightly" } : deployment => {
            role_id                               = "AROAABCDEFGHIJKLMN56"
            role_arn                              = "arn:aws:iam::222222222222:role/orchard-private"
            source_repository                     = "222222222222.dkr.ecr.us-east-1.amazonaws.com/${repository}"
            policy_revision                       = "review-1"
          }
        }
      }
    }
  }
  assert {
    condition     = length(aws_api_gateway_method.public_submit) == 0 && length(aws_api_gateway_method.public_release) == 4 && output.public_beacon_api != null
    error_message = "The owner can decide over the public API although CI submits privately."
  }
}

run "refuse_a_public_operator_who_could_do_nothing" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = { AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["submitter"], public = true } }
        publishers = {
          for deployment, repository in { release = "orchard", nightly = "orchard-nightly" } : deployment => {
            role_id                               = "AROAABCDEFGHIJKLMN56"
            role_arn                              = "arn:aws:iam::222222222222:role/orchard-private"
            source_repository                     = "222222222222.dkr.ecr.us-east-1.amazonaws.com/${repository}"
            policy_revision                       = "review-1"
          }
        }
      }
    }
  }
  expect_failures = [aws_api_gateway_rest_api_policy.public[0]]
}

run "refuse_a_release_in_the_canary_project" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader"] }
          AROAABCDEFGHIJKLMN13 = { arn = "arn:aws:iam::000000000000:role/fixture-canary-op", roles = ["canary_operator"] }
        }
        publishers = {
          for deployment, repository in { release = "orchard", nightly = "orchard-nightly" } : deployment => {
            role_id                               = "AROAABCDEFGHIJKLMN56"
            role_arn                              = "arn:aws:iam::222222222222:role/orchard-private"
            source_repository                     = "222222222222.dkr.ecr.us-east-1.amazonaws.com/${repository}"
            policy_revision                       = "review-1"
          }
        }
      }
    }
    canary = {
      project           = "orchard", run_id = "one-wake", request_id = "one-operation",
      function_arn      = "arn:aws:lambda:us-east-1:000000000000:function:fixture-target", alias = "qualify",
      provider_role_arn = "arn:aws:iam::000000000000:role/fixture-provider",
      issuer_key_arn    = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000001",
      issuer_public_key = "AQAB", marker_bucket = "fixture-canary-markers",
    }
  }
  expect_failures = [aws_api_gateway_rest_api_policy.private]
}

run "refuse_a_public_owner_without_a_release" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = { AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-owner", roles = ["reader"], public = true } }
      }
    }
    releases = null
  }
  expect_failures = [aws_api_gateway_rest_api_policy.public[0]]
}
