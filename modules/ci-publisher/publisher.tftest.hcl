mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_data "aws_ecr_repository" {
    defaults = {
      image_tag_mutability = "IMMUTABLE"
      repository_url       = "111111111111.dkr.ecr.us-east-1.amazonaws.com/weather/api"
    }
  }
}

variables {
  account_id        = "111111111111"
  region            = "us-east-1"
  project           = "weather"
  deployment        = "api"
  policy_revision   = "review-1"
  repository_name   = "weather/api"
  role_name         = "weather-ci"
  oidc_provider_arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
  oidc_subject      = "repo:example@1/weather@2:environment:release"
  beacon_api        = { execution_arn = "arn:aws:execute-api:us-east-1:222222222222:stageapi", stage = "control" }
}

run "bind_existing_immutable_repository" {
  command = plan

  assert {
    condition     = length(aws_ecr_repository.entry) == 0
    error_message = "Binding an existing repository must not create another one."
  }
  assert {
    condition = alltrue([
      for permission in jsondecode(aws_iam_role_policy.publisher.policy).Statement :
      permission.Resource == "arn:aws:ecr:us-east-1:111111111111:repository/weather/api" ||
      permission.Action == "ecr:GetAuthorizationToken" && permission.Resource == "*" ||
      permission.Action == "execute-api:Invoke" && try(toset(permission.Resource) == toset([
        "arn:aws:execute-api:us-east-1:222222222222:stageapi/control/POST/v1/projects/weather/operations",
        "arn:aws:execute-api:us-east-1:222222222222:stageapi/control/GET/v1/projects/weather/operations/*",
      ]), false)
    ])
    error_message = "Publisher policy must only allow first-stage ECR, submitting a release and reading its project's releases."
  }
  assert {
    condition     = one(jsondecode(aws_iam_role.publisher.assume_role_policy).Statement).Condition.StringEquals["token.actions.githubusercontent.com:sub"] == var.oidc_subject
    error_message = "OIDC trust must use exact immutable subject equality."
  }
}

run "create_first_stage_repository" {
  command = plan
  variables { create_repository = true }
  assert {
    condition     = one(aws_ecr_repository.entry).image_tag_mutability == "IMMUTABLE" && !one(aws_ecr_repository.entry).force_delete
    error_message = "Keep the created repository immutable and protect retained images."
  }
}

run "reject_other_account" {
  command = plan
  variables { account_id = "333333333333" }
  expect_failures = [aws_iam_role.publisher]
}

run "reject_unprotected_subject_pattern" {
  command = plan
  variables { oidc_subject = "repo:example@1/weather@2:ref:refs/heads/*" }
  expect_failures = [var.oidc_subject]
}
