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
        AROAABCDEFGHIJKLMN12 = {
          arn   = "arn:aws:iam::000000000000:role/fixture-operator"
          roles = ["submitter", "reader", "canceller"]
        }
      }
    }
  }
}

run "private_paused_defaults" {
  command = plan

  assert {
    condition = (
      aws_ecs_service.beacon.desired_count == 0 && aws_ecs_service.beacon.deployment_maximum_percent == 100 &&
      aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 0 &&
      length(aws_api_gateway_resource.private_canary_action) == 0 &&
      !aws_ecs_service.beacon.network_configuration[0].assign_public_ip
    )
    error_message = "The default must start no ECS task and allow zero Worker concurrency."
  }
  assert {
    condition = (
      toset(one(aws_api_gateway_rest_api.beacon.endpoint_configuration).types) == toset(["PRIVATE"]) &&
      length(aws_api_gateway_rest_api.public) == 0 && output.public_beacon_api == null &&
      alltrue([for route in aws_api_gateway_method.private : route.authorization == "AWS_IAM"]) &&
      one(one(aws_ecs_task_definition.beacon.volume).s3files_volume_configuration).access_point_arn == var.storage.access_point_arn
    )
    error_message = "The API must be private and require IAM, and the task must use the bound retained access point."
  }
  assert {
    condition = toset([for rule in aws_lambda_permission.private : rule.source_arn]) == toset([
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/GET/v1/projects/*/operations",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/GET/v1/projects/*/operations/*",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/GET/v1/projects/*/operations/*/events",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/approval",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/cancel",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/retry",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/claim",
      "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/report",
    ])
    error_message = "The private proxy must allow matched route ARNs for the supported routes."
  }
  assert {
    condition = (
      aws_api_gateway_resource.private_project.path_part == "{project}" &&
      aws_api_gateway_resource.private_operation.path_part == "{operation}" &&
      alltrue([
        for action in ["claim", "report"] :
        aws_api_gateway_resource.private_operation_action[action].path_part == action &&
        aws_api_gateway_method.private[action].http_method == "POST" &&
        aws_api_gateway_integration.private[action].type == "AWS_PROXY" &&
        aws_api_gateway_integration.private[action].uri == aws_lambda_function.proxy.invoke_arn &&
        keys(aws_api_gateway_method.private[action].request_parameters) ==
        tolist(["method.request.path.operation", "method.request.path.project"])
      ])
    )
    error_message = "Worker claim and report must be explicit, IAM-authenticated routes with two single-segment path parameters."
  }
}

run "reject_more_than_one_task" {
  command = plan
  variables { runtime_count = 2 }
  expect_failures = [var.runtime_count]
}

run "stage_canary_at_zero_concurrency" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-submitter", roles = ["submitter"] }
          AROAABCDEFGHIJKLMN13 = { arn = "arn:aws:iam::000000000000:role/fixture-canary-op", roles = ["canary_operator"] }
        }
      }
    }
    canary = {
      project           = "orchard", run_id = "one-wake", request_id = "one-operation",
      function_arn      = "arn:aws:lambda:us-east-1:000000000000:function:fixture-target", alias = "qualify",
      provider_role_arn = "arn:aws:iam::000000000000:role/fixture-provider",
      issuer_key_arn    = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000001",
      issuer_public_key = "AQAB", marker_bucket = "fixture-canary-markers",
      worker_version    = "7",
    }
  }

  assert {
    condition = (
      aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 0 &&
      aws_lambda_function.worker["orchard"].publish &&
      alltrue([
        for action in ["wake", "claim", "report"] :
        aws_lambda_permission.private["canary-${action}"].source_arn ==
        "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/canary/${action}"
      ]) &&
      contains([for entry in jsondecode(aws_iam_role_policy.storage.policy).Statement : entry.Action == "lambda:InvokeFunction" ?
      try(entry.Effect == "Deny" && entry.Resource == "*", false) : false], true)
    )
    error_message = "A staged canary admits private POST traffic while keeping the Worker at zero concurrency and denying Beacon Lambda invocation."
  }
  assert {
    condition = anytrue([
      for entry in jsondecode(aws_api_gateway_rest_api_policy.private.policy).Statement :
      try(entry.Effect == "Deny" && entry.Resource == "execute-api:/*" &&
      contains(entry.Condition.ArnEquals["aws:PrincipalArn"], "arn:aws:iam::000000000000:role/fixture-canary-op"), false)
    ])
    error_message = "A staged canary explicitly denies the wake principal before arming."
  }
}

run "arm_only_the_pinned_canary" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-reader", roles = ["reader"] }
          AROAABCDEFGHIJKLMN13 = { arn = "arn:aws:iam::000000000000:role/fixture-canary-op", roles = ["canary_operator"] }
        }
      }
    }
    canary = {
      project           = "orchard", run_id = "one-wake", request_id = "one-operation",
      function_arn      = "arn:aws:lambda:us-east-1:000000000000:function:fixture-target", alias = "qualify",
      provider_role_arn = "arn:aws:iam::000000000000:role/fixture-provider",
      issuer_key_arn    = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000001",
      issuer_public_key = "AQAB", marker_bucket = "fixture-canary-markers",
      worker_version    = "7", worker_concurrency = 1,
    }
  }

  assert {
    condition = (
      aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 1 &&
      one(aws_lambda_function.worker["orchard"].environment).variables["BEACON_DISPATCH_ENABLED"] == "false" &&
      alltrue([
        for action in ["wake", "claim", "report"] :
        aws_lambda_permission.private["canary-${action}"].source_arn ==
        "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/*/operations/*/canary/${action}"
      ]) &&
      contains([for entry in jsondecode(aws_iam_role_policy.storage.policy).Statement : entry.Action == "lambda:InvokeFunction" ?
      try(entry.Effect == "Allow" && endswith(entry.Resource, ":7"), false) : false], true)
    )
    error_message = "Only the numbered canary Worker receives a wake grant, and general dispatch stays disabled."
  }
  assert {
    condition = anytrue([
      for entry in jsondecode(aws_api_gateway_rest_api_policy.private.policy).Statement :
      try(entry.Effect == "Deny" && endswith(entry.NotResource, "/canary/wake") &&
      contains(entry.Condition.ArnEquals["aws:PrincipalArn"], "arn:aws:iam::000000000000:role/fixture-canary-op"), false)
    ])
    error_message = "The armed canary explicitly denies all other routes to the wake principal."
  }
}

run "scope_ci_publisher_to_project_admission" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-reader", roles = ["reader"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::111111111111:role/orchard-publisher"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/orchard"
            policy_revision   = "review-1"
          }
        }
      }
    }
  }

  assert {
    condition = alltrue([
      for effect in ["Allow", "Deny"] : anytrue([
        for entry in jsondecode(aws_api_gateway_rest_api_policy.private.policy).Statement :
        entry.Effect == effect && (effect == "Allow" ?
          try(entry.Resource == "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/orchard/operations" &&
          contains(entry.Principal.AWS, "arn:aws:iam::111111111111:role/orchard-publisher"), false) :
          try(entry.NotResource == "arn:aws:execute-api:us-east-1:000000000000:fixture/control/POST/v1/projects/orchard/operations" &&
        contains(entry.Condition.ArnEquals["aws:PrincipalArn"], "arn:aws:iam::111111111111:role/orchard-publisher"), false))
      ])
    ])
    error_message = "Publisher must be explicitly allowed on its exact POST and denied on every other API route."
  }
}

run "publishers_opt_in_to_scoped_public_admission" {
  command = plan

  override_resource {
    target = aws_api_gateway_rest_api.public[0]
    values = { execution_arn = "arn:aws:execute-api:us-east-1:000000000000:publicfixture" }
  }

  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-reader", roles = ["reader"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::111111111111:role/orchard-hosted"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/orchard"
            policy_revision   = "review-1"
            public_admission  = true
          }
          internal = {
            role_id           = "AROAABCDEFGHIJKLMN78"
            role_arn          = "arn:aws:iam::111111111111:role/orchard-private"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/orchard-internal"
            policy_revision   = "review-1"
          }
        }
      }
      weather = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-reader", roles = ["reader"] }
        }
      }
    }
  }

  assert {
    condition = (
      toset(one(aws_api_gateway_rest_api.public[0].endpoint_configuration).types) == toset(["REGIONAL"]) &&
      toset(keys(aws_api_gateway_method.public_submit)) == toset(["orchard"]) &&
      aws_api_gateway_method.public_submit["orchard"].http_method == "POST" &&
      aws_api_gateway_method.public_submit["orchard"].authorization == "AWS_IAM" &&
      aws_api_gateway_integration.public_submit["orchard"].uri == aws_lambda_function.proxy.invoke_arn &&
      aws_lambda_permission.public_submit["orchard"].source_arn == "arn:aws:execute-api:us-east-1:000000000000:publicfixture/control/POST/v1/projects/orchard/operations" &&
      aws_ecs_service.beacon.desired_count == 0 && !one(aws_ecs_service.beacon.network_configuration).assign_public_ip
    )
    error_message = "Hosted CI has one authenticated release route through the existing proxy and private task."
  }

  assert {
    condition = alltrue([
      for entry in jsondecode(aws_api_gateway_rest_api_policy.public[0].policy).Statement :
      entry.Resource == aws_lambda_permission.public_submit["orchard"].source_arn &&
      toset(try(entry.Principal.AWS, entry.Condition.ArnNotEquals["aws:PrincipalArn"])) == toset(["arn:aws:iam::111111111111:role/orchard-hosted"])
    ]) && length(jsondecode(aws_api_gateway_rest_api_policy.public[0].policy).Statement) == 2
    error_message = "The hosted publisher alone can call its exact route, including against principals with same-account identity grants."
  }
}

run "reject_mixed_admission_for_a_shared_publisher_role" {
  command = plan

  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-reader", roles = ["reader"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::111111111111:role/orchard-publisher"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/orchard"
            policy_revision   = "review-1"
            public_admission  = true
          }
          internal = {
            role_id           = "AROAABCDEFGHIJKLMN56"
            role_arn          = "arn:aws:iam::111111111111:role/orchard-publisher"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/orchard-internal"
            policy_revision   = "review-1"
          }
        }
      }
    }
  }

  expect_failures = [aws_api_gateway_rest_api_policy.public[0]]
}

run "ssm_worker_staged_at_zero" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-operator", roles = ["reader"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN87"
            role_arn          = "arn:aws:iam::111111111111:role/publisher"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/weather"
            policy_revision   = "enrollment-3"
          }
        }
      }
    }
    ssm_qualifications = {
      orchard = {
        deployment = "release"
        account_id = "111111111111"
        target = {
          region          = "us-east-1"
          instance_id     = "i-1234567890abcdef0"
          deployment_role = "arn:aws:iam::111111111111:role/fixture-deploy"
          observe_document = {
            arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureObserve", version = "2",
            sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
          }
          apply_document = {
            arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureApply", version = "3",
            sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
          }
        }
        smoke_document = {
          arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureSmoke", version = "4",
          sha256 = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
        }
      }
    }
  }
  assert {
    condition = (
      aws_lambda_function.worker["orchard"].publish &&
      aws_lambda_function.worker["orchard"].timeout == 120 &&
      aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 0 &&
      aws_lambda_function.worker["orchard"].environment[0].variables.JAWS_WORKER_MODE == "private-api-ssm" &&
      length(local.ssm_active) == 0 &&
      !strcontains(aws_iam_role_policy.worker["orchard"].policy, "sts:AssumeRole") &&
      !strcontains(aws_ecs_task_definition.beacon.container_definitions, "BEACON_SSM_ROUTES")
    )
    error_message = "Staging must publish the scoped Worker with neither concurrency nor provider authority."
  }
}

run "ssm_activate_only_the_reviewed_route" {
  command = plan
  variables {
    projects = {
      orchard = {
        operators = {
          AROAABCDEFGHIJKLMN12 = { arn = "arn:aws:iam::000000000000:role/fixture-operator", roles = ["reader"] }
        }
        publishers = {
          release = {
            role_id           = "AROAABCDEFGHIJKLMN87"
            role_arn          = "arn:aws:iam::111111111111:role/publisher"
            source_repository = "111111111111.dkr.ecr.us-east-1.amazonaws.com/weather"
            policy_revision   = "enrollment-3"
          }
        }
      }
    }
    ssm_qualifications = {
      orchard = {
        deployment     = "release"
        account_id     = "111111111111"
        enabled        = true
        worker_version = "7"
        target = {
          region          = "us-east-1"
          instance_id     = "i-1234567890abcdef0"
          deployment_role = "arn:aws:iam::111111111111:role/fixture-deploy"
          observe_document = {
            arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureObserve", version = "2",
            sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
          }
          apply_document = {
            arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureApply", version = "3",
            sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
          }
        }
        smoke_document = {
          arn    = "arn:aws:ssm:us-east-1:111111111111:document/FixtureSmoke", version = "4",
          sha256 = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
        }
      }
    }
  }
  assert {
    condition = (
      aws_lambda_function.worker["orchard"].reserved_concurrent_executions == 1 &&
      endswith(local.ssm_active["orchard"].worker_arn, ":7") &&
      local.ssm_active["orchard"].binding_digest == format("sha256:%s", sha256(local.ssm_worker_bindings["orchard"])) &&
      length(local.wake_versions) == 1 &&
      length(local.ssm_worker_routes["orchard"]) == 2 &&
      alltrue([for action in ["claim", "report"] :
        endswith(local.ssm_worker_routes["orchard"][index(["claim", "report"], action)], format("/orchard/operations/*/%s", action))
      ]) &&
      strcontains(aws_iam_role_policy.worker["orchard"].policy, "arn:aws:iam::111111111111:role/fixture-deploy") &&
      strcontains(aws_ecs_task_definition.beacon.container_definitions, "BEACON_SSM_ROUTES")
    )
    error_message = "Only the numbered Worker, exact provider role and project claim and report endpoints may be enabled."
  }
}
