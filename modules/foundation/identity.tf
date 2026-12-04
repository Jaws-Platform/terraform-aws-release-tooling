data "aws_caller_identity" "current" {
  lifecycle {
    postcondition {
      condition     = self.account_id == var.account_id
      error_message = "The AWS provider is authenticated to a different account than account_id."
    }
  }
}

data "aws_region" "current" {
  lifecycle {
    postcondition {
      condition     = self.region == var.region
      error_message = "The AWS provider is configured for a different Region than region."
    }
  }
}

data "aws_partition" "current" {
  lifecycle {
    postcondition {
      condition     = self.partition == "aws"
      error_message = "This foundation uses the commercial AWS partition for ECR Public and AWS regional services."
    }
  }
}
