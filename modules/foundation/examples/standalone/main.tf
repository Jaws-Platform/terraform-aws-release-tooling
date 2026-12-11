terraform {
  required_version = "= 1.13.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.73.0"
    }
  }
}

variable "account_id" {
  type        = string
  description = "Expected owner account for the standalone plan."
}

variable "region" {
  type        = string
  description = "AWS Region for the standalone plan."
}

variable "availability_zone_id" {
  type        = string
  description = "Available AWS Availability Zone ID for the standalone plan."
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]
}

module "foundation" {
  source                 = "../.."
  account_id             = var.account_id
  region                 = var.region
  name                   = "example-release-tooling"
  beacon_role_name       = "example-beacon"
  release_table_name     = "example-releases"
  worker_repository_name = "example/worker"
  network = {
    managed = {
      availability_zone_id = var.availability_zone_id
      vpc_cidr             = "10.70.0.0/24"
      public_subnet_cidr   = "10.70.0.0/26"
      private_subnet_cidr  = "10.70.0.64/26"
    }
  }
}

output "subnet_ids" {
  value = module.foundation.subnet_ids
}

output "security_group_ids" {
  value = module.foundation.security_group_ids
}

output "worker_repository_url" {
  value = module.foundation.worker_repository_url
}
