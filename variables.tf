variable "tooling_account" {
  type = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.tooling_account))
    error_message = "Select the registered twelve-digit tooling account."
  }
}

variable "region" {
  type = string
  validation {
    condition     = can(regex("^(us|eu|ap|sa|ca|me|af|il|mx)-[a-z0-9]+-[0-9]+$", var.region))
    error_message = "Select a commercial AWS region."
  }
}

variable "subnet_ids" {
  type = set(string)
  validation {
    condition     = length(var.subnet_ids) > 0 && length(var.subnet_ids) <= 16
    error_message = "Supply between one and sixteen existing subnets for the Beacon task."
  }
}

variable "security_group_ids" {
  type = set(string)
  validation {
    condition     = length(var.security_group_ids) > 0 && length(var.security_group_ids) <= 5
    error_message = "Supply between one and five existing security groups for the Beacon task."
  }
}

variable "cluster_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{1,255}$", var.cluster_name))
    error_message = "Supply a valid ECS cluster name."
  }
}

variable "service_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_-]{1,255}$", var.service_name))
    error_message = "Supply a valid ECS service and task family name."
  }
}

variable "table_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{3,255}$", var.table_name))
    error_message = "Supply a valid DynamoDB table name."
  }
}

variable "task_execution_role_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.task_execution_role_name))
    error_message = "Supply a valid task execution role name."
  }
}

variable "beacon_role_name" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.beacon_role_name))
    error_message = "Supply a valid Beacon task role name."
  }
}

variable "beacon_image" {
  description = "Linux x86_64 Beacon image in ECR Public or private ECR, pinned by digest."
  type        = string
  validation {
    condition = (
      can(regex("^[0-9]{12}\\.dkr\\.ecr\\.(us|eu|ap|sa|ca|me|af|il|mx)-[a-z0-9]+-[0-9]+\\.amazonaws\\.com/[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*(/[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*)*@sha256:[0-9a-f]{64}$", var.beacon_image)) ||
      (
        can(regex("^public\\.ecr\\.aws/[a-z][a-z0-9]+([._-][a-z0-9]+)*/([a-z0-9]+([._-][a-z0-9]+)*/)*[a-z0-9]+([._-][a-z0-9]+)*@sha256:[0-9a-f]{64}$", var.beacon_image)) &&
        can(regex("^public\\.ecr\\.aws/[^/]{2,50}/[^@]{2,205}@", var.beacon_image)) &&
        can(regex("^[^@]{1,255}@", var.beacon_image))
      )
    )
    error_message = "Use an ECR Public (public.ecr.aws/alias/repository) or private ECR image URI pinned by sha256 digest for Beacon."
  }
}

variable "worker_image" {
  description = "Linux x86_64 Lambda worker image in private ECR in the function region, pinned by digest."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}\\.dkr\\.ecr\\.(us|eu|ap|sa|ca|me|af|il|mx)-[a-z0-9]+-[0-9]+\\.amazonaws\\.com/[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*(/[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*)*@sha256:[0-9a-f]{64}$", var.worker_image))
    error_message = "Use a private ECR repository URI and immutable sha256 digest for the worker."
  }
}

variable "projects" {
  description = "Exact release project labels and owner-selected names for their worker functions and roles."
  type = map(object({
    function_name = string
    role_name     = string
  }))
  default = {}
  validation {
    condition = alltrue([
      for name, worker in var.projects :
      length(name) <= 2048 &&
      can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*$", name)) &&
      can(regex("^[A-Za-z0-9_-]{1,64}$", worker.function_name)) &&
      can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", worker.role_name))
    ])
    error_message = "Supply contract-valid project keys, Lambda function names, and IAM role names."
  }
}

variable "qualification" {
  description = "Optional isolated project worker and receipt names. The caller keeps its partition free of deployment policies and seeds a controlled due release."
  type = object({
    project_name      = string
    function_name     = string
    role_name         = string
    queue_name        = string
    audit_bucket_name = string
    trail_name        = string
    audit_prefix      = string
  })
  default = null
  validation {
    condition = var.qualification == null ? true : (
      can(regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$", var.qualification.project_name)) &&
      can(regex("^[A-Za-z0-9_-]{1,64}$", var.qualification.function_name)) &&
      can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.qualification.role_name)) &&
      can(regex("^[A-Za-z0-9_-]{1,80}$", var.qualification.queue_name)) &&
      can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.qualification.audit_bucket_name)) &&
      can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{1,126}[A-Za-z0-9]$", var.qualification.trail_name)) &&
      length(var.qualification.audit_prefix) <= 128 &&
      can(regex("^[A-Za-z0-9][A-Za-z0-9_-]*(/[A-Za-z0-9][A-Za-z0-9_-]*)*$", var.qualification.audit_prefix))
    )
    error_message = "Supply valid AWS names and a literal S3 key prefix for the isolated qualification worker and its receipts."
  }
}

variable "permissions_boundaries" {
  description = "Caller-owned IAM policy ARNs used as role boundaries. Keys in workers are project names. Qualification requires boundaries for its worker, task execution, and Beacon."
  type = object({
    task_execution = optional(string)
    beacon         = optional(string)
    workers        = optional(map(string), {})
  })
  default  = {}
  nullable = false
  validation {
    condition = alltrue([
      for arn in concat([var.permissions_boundaries.task_execution, var.permissions_boundaries.beacon], values(var.permissions_boundaries.workers)) :
      arn == null ? true : can(regex("^arn:aws:iam::[0-9]{12}:policy/[A-Za-z0-9_+=,.@/-]+$", arn))
    ])
    error_message = "Use exact commercial IAM policy ARNs for permissions boundaries."
  }
}
