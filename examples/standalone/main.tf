terraform {
  required_version = "= 1.13.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.73.0"
    }
  }
}

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.tooling_account]
}

module "runtime" {
  source = "../.."

  tooling_account          = var.tooling_account
  region                   = var.region
  subnet_ids               = var.subnet_ids
  security_group_ids       = var.security_group_ids
  cluster_name             = "release-tooling"
  service_name             = "release-scheduler"
  table_name               = "release-records"
  task_execution_role_name = "release-scheduler-execution"
  beacon_role_name         = "release-scheduler"
  beacon_image             = var.beacon_image
  worker_image             = var.worker_image
  projects = {
    example = {
      function_name = "example-release-worker"
      role_name     = "example-release-worker"
    }
  }
}
