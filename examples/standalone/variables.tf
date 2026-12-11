variable "tooling_account" { type = string }
variable "region" { type = string }
variable "subnet_ids" { type = set(string) }
variable "security_group_ids" { type = set(string) }
variable "beacon_image" { type = string }
variable "worker_image" { type = string }
