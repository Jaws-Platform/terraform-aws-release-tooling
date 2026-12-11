variable "account_id" {
  type = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Provide the exact first-stage AWS account."
  }
}

variable "region" {
  type = string
  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.region))
    error_message = "Provide the exact first-stage AWS Region."
  }
}

variable "project" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$", var.project))
    error_message = "Use an enrolled Beacon project name."
  }
}

variable "deployment" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$", var.deployment))
    error_message = "Use an enrolled Beacon deployment name."
  }
}

variable "policy_revision" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$", var.policy_revision))
    error_message = "Use the enrolled policy revision."
  }
}

variable "repository_name" {
  type = string
  validation {
    condition     = length(var.repository_name) <= 256 && can(regex("^[a-z0-9]+([._/-][a-z0-9]+)*$", var.repository_name))
    error_message = "Provide the exact first-stage ECR repository name."
  }
}

variable "create_repository" {
  type    = bool
  default = false
}

variable "role_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.role_name))
    error_message = "Use a valid IAM role name."
  }
}

variable "oidc_provider_arn" {
  type = string
}

variable "oidc_subject" {
  type = string
  validation {
    condition     = can(regex("^repo:[A-Za-z0-9_.-]+@[0-9]+/[A-Za-z0-9_.-]+@[0-9]+:(ref:refs/(heads|tags)/[^:*?[:space:]]+|environment:[^:*?[:space:]]+)$", var.oidc_subject))
    error_message = "Use an exact immutable GitHub OIDC repository subject for a protected ref or deployment environment."
  }
}

variable "beacon_api" {
  type = object({ execution_arn = string, stage = string })
  validation {
    condition = (can(regex("^arn:aws:execute-api:[a-z0-9-]+:[0-9]{12}:[a-z0-9]+$", var.beacon_api.execution_arn)) &&
    can(regex("^[A-Za-z0-9_-]{1,128}$", var.beacon_api.stage)))
    error_message = "Use the exact enrolled Beacon execution ARN and stage."
  }
}
