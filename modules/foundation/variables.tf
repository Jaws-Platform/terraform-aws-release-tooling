variable "account_id" {
  type        = string
  nullable    = false
  description = "AWS account ID expected from the caller's authenticated provider."

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "region" {
  type        = string
  nullable    = false
  description = "Commercial AWS Region for the network and private worker ECR mirror."

  validation {
    condition     = can(regex("^[a-z]{2}-[a-z]+-[0-9]+$", var.region))
    error_message = "region must be an AWS Region such as us-east-1."
  }
}

variable "name" {
  type        = string
  nullable    = false
  description = "Prefix for the managed VPC, subnets, routes, NAT and Beacon security group names."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,62}[a-z0-9]$", var.name))
    error_message = "name must be 2 to 64 lowercase letters, digits, or hyphens, with alphanumeric ends."
  }
}

variable "network" {
  type = object({
    managed = optional(object({
      availability_zone_id = string
      vpc_cidr             = string
      public_subnet_cidr   = string
      private_subnet_cidr  = string
      zone_label           = optional(string, "a")
    }))
    existing = optional(object({
      vpc_id             = string
      subnet_ids         = set(string)
      security_group_ids = set(string)
    }))
  })
  nullable    = false
  description = "Choose a new single-AZ managed gateway network or bind existing private subnets and security groups."

  validation {
    condition     = (var.network.managed != null) != (var.network.existing != null)
    error_message = "Set exactly one of network.managed or network.existing."
  }

  validation {
    condition = var.network.managed == null ? true : try(
      can(regex("^[a-z0-9-]+-az[0-9]+$", var.network.managed.availability_zone_id)) &&
      can(regex("^[a-z0-9]{1,12}$", var.network.managed.zone_label)) &&
      alltrue([
        for cidr in [var.network.managed.vpc_cidr, var.network.managed.public_subnet_cidr, var.network.managed.private_subnet_cidr] :
        can(cidrnetmask(cidr)) &&
        cidr == "${cidrhost(cidr, 0)}/${tonumber(split("/", cidr)[1])}" &&
        tonumber(split("/", cidr)[1]) >= 16 &&
        tonumber(split("/", cidr)[1]) <= 28
    ]), false)
    error_message = "Managed networking requires an Availability Zone ID, an alphanumeric zone label, and canonical IPv4 CIDRs between /16 and /28."
  }

  validation {
    condition = var.network.existing == null ? true : try(
      can(regex("^vpc-([0-9a-f]{8}|[0-9a-f]{17})$", var.network.existing.vpc_id)) &&
      length(var.network.existing.subnet_ids) >= 1 &&
      length(var.network.existing.subnet_ids) <= 16 &&
      alltrue([for id in var.network.existing.subnet_ids : can(regex("^subnet-([0-9a-f]{8}|[0-9a-f]{17})$", id))]) &&
      length(var.network.existing.security_group_ids) >= 1 &&
      length(var.network.existing.security_group_ids) <= 5 &&
    alltrue([for id in var.network.existing.security_group_ids : can(regex("^sg-([0-9a-f]{8}|[0-9a-f]{17})$", id))]), false)
    error_message = "Existing networking requires a VPC ID, 1 to 16 subnet IDs, and 1 to 5 security group IDs."
  }
}

variable "beacon_role_name" {
  type        = string
  nullable    = false
  description = "Name of the Beacon task role at IAM path / for the managed DynamoDB endpoint policy."

  validation {
    condition     = can(regex("^[A-Za-z0-9_+=,.@-]{1,64}$", var.beacon_role_name))
    error_message = "beacon_role_name must be an IAM role name at path /."
  }
}

variable "release_table_name" {
  type        = string
  nullable    = false
  description = "Release status DynamoDB table name for the managed endpoint policy."

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]{3,255}$", var.release_table_name))
    error_message = "release_table_name must be a valid DynamoDB table name."
  }
}

variable "worker_repository_name" {
  type        = string
  nullable    = false
  description = "Name, without registry hostname or tag, of the regional private ECR worker mirror."

  validation {
    condition     = length(var.worker_repository_name) >= 2 && length(var.worker_repository_name) <= 256 && can(regex("^[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*(/[a-z0-9]+(([._]|__|-+)[a-z0-9]+)*)*$", var.worker_repository_name))
    error_message = "worker_repository_name must be a valid private ECR repository name."
  }
}

variable "create_worker_repository" {
  type        = bool
  default     = true
  nullable    = false
  description = "Create the protected mirror repository. When false, read an existing immutable repository."
}

variable "tags" {
  type        = map(string)
  default     = {}
  nullable    = false
  description = "Additional tags for AWS resources the module creates."
}
