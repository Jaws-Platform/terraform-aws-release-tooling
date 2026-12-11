mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-west-2" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_availability_zones" {
    defaults = { zone_ids = ["usw2-az1", "usw2-az2"] }
  }
  mock_data "aws_vpc" {
    defaults = {
      owner_id            = "111122223333"
      state               = "available"
      enable_dns_support  = true
      main_route_table_id = "rtb-0123456789abcdef0"
    }
  }
  mock_data "aws_subnet" {
    defaults = {
      vpc_id                     = "vpc-0123456789abcdef0"
      owner_id                   = "111122223333"
      state                      = "available"
      map_public_ip_on_launch    = false
      ipv6_native                = false
      available_ip_address_count = 16
    }
  }
  mock_data "aws_security_group" {
    defaults = {
      vpc_id = "vpc-0123456789abcdef0"
      arn    = "arn:aws:ec2:us-west-2:111122223333:security-group/sg-0123456789abcdef0"
    }
  }
  mock_data "aws_route_tables" {
    defaults = { ids = [] }
  }
  mock_data "aws_route_table" {
    defaults = {
      vpc_id   = "vpc-0123456789abcdef0"
      owner_id = "111122223333"
      routes = [{
        carrier_gateway_id         = ""
        cidr_block                 = "0.0.0.0/0"
        core_network_arn           = ""
        destination_prefix_list_id = ""
        egress_only_gateway_id     = ""
        gateway_id                 = ""
        instance_id                = "i-0123456789abcdef0"
        ipv6_cidr_block            = ""
        local_gateway_id           = ""
        nat_gateway_id             = ""
        network_interface_id       = "eni-0123456789abcdef0"
        odb_network_arn            = ""
        transit_gateway_id         = ""
        vpc_endpoint_id            = ""
        vpc_peering_connection_id  = ""
      }]
    }
  }
  mock_data "aws_ecr_repository" {
    defaults = {
      arn                  = "arn:aws:ecr:us-west-2:111122223333:repository/platform/worker"
      repository_url       = "111122223333.dkr.ecr.us-west-2.amazonaws.com/platform/worker"
      image_tag_mutability = "IMMUTABLE"
    }
  }
}

variables {
  account_id             = "111122223333"
  region                 = "us-west-2"
  name                   = "platform-releases"
  beacon_role_name       = "platform-beacon-task"
  release_table_name     = "platform-releases"
  worker_repository_name = "platform/worker"
  network = {
    managed = {
      availability_zone_id = "usw2-az1"
      vpc_cidr             = "10.70.0.0/24"
      public_subnet_cidr   = "10.70.0.0/26"
      private_subnet_cidr  = "10.70.0.64/26"
    }
  }
}

run "managed_public_gateway_and_private_task_network" {
  command = plan

  assert {
    condition = (
      output.network_mode == "managed" &&
      output.qualification_required &&
      aws_vpc.tooling[0].enable_dns_hostnames &&
      aws_vpc.tooling[0].enable_dns_support &&
      aws_subnet.public[0].availability_zone_id == "usw2-az1" &&
      aws_subnet.private[0].availability_zone_id == "usw2-az1" &&
      !aws_subnet.private[0].map_public_ip_on_launch &&
      aws_nat_gateway.public[0].availability_mode == "zonal" &&
      aws_nat_gateway.public[0].connectivity_type == "public" &&
      aws_eip.nat[0].domain == "vpc" &&
      aws_route.public_default[0].destination_cidr_block == "0.0.0.0/0" &&
      aws_route.private_default[0].destination_cidr_block == "0.0.0.0/0" &&
      aws_vpc_security_group_egress_rule.beacon_https[0].cidr_ipv4 == "0.0.0.0/0" &&
      aws_vpc_security_group_egress_rule.beacon_https[0].ip_protocol == "tcp" &&
      aws_vpc_security_group_egress_rule.beacon_https[0].from_port == 443 &&
      aws_vpc_security_group_egress_rule.beacon_https[0].to_port == 443
    )
    error_message = "Managed egress must use one public zonal gateway and supply HTTPS-only egress to private Beacon tasks."
  }

  assert {
    condition = (
      aws_vpc_endpoint.dynamodb[0].vpc_endpoint_type == "Gateway" &&
      aws_vpc_endpoint.dynamodb[0].service_name == "com.amazonaws.us-west-2.dynamodb" &&
      length(jsondecode(aws_vpc_endpoint.dynamodb[0].policy).Statement) == 1 &&
      jsondecode(aws_vpc_endpoint.dynamodb[0].policy).Statement[0].Action == "dynamodb:Query" &&
      jsondecode(aws_vpc_endpoint.dynamodb[0].policy).Statement[0].Resource == "arn:aws:dynamodb:us-west-2:111122223333:table/platform-releases" &&
      jsondecode(aws_vpc_endpoint.dynamodb[0].policy).Statement[0].Condition.ArnEquals["aws:PrincipalArn"] == "arn:aws:iam::111122223333:role/platform-beacon-task"
    )
    error_message = "The DynamoDB gateway endpoint must authorize only the reviewed Beacon task role to query the release table."
  }

  assert {
    condition = (
      aws_ecr_repository.worker[0].name == "platform/worker" &&
      aws_ecr_repository.worker[0].image_tag_mutability == "IMMUTABLE" &&
      !aws_ecr_repository.worker[0].force_delete &&
      aws_ecr_repository.worker[0].encryption_configuration[0].encryption_type == "AES256" &&
      aws_ecr_repository.worker[0].image_scanning_configuration[0].scan_on_push
    )
    error_message = "Create an encrypted worker mirror with immutable tags, scan on push, and images protected from force deletion."
  }
}

run "existing_private_network_uses_customer_nat_instance" {
  command = plan

  variables {
    create_worker_repository = false
    network = {
      existing = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-1123456789abcdef0"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  override_data {
    target = data.aws_route_tables.explicit["subnet-1123456789abcdef0"]
    values = { ids = ["rtb-1123456789abcdef0"] }
  }

  assert {
    condition = (
      output.network_mode == "existing" &&
      output.qualification_required &&
      output.vpc_id == "vpc-0123456789abcdef0" &&
      toset(output.subnet_ids) == toset(["subnet-0123456789abcdef0", "subnet-1123456789abcdef0"]) &&
      toset(output.security_group_ids) == toset(["sg-0123456789abcdef0"]) &&
      data.aws_route_table.effective["subnet-0123456789abcdef0"].route_table_id == "rtb-0123456789abcdef0" &&
      data.aws_route_table.effective["subnet-1123456789abcdef0"].route_table_id == "rtb-1123456789abcdef0" &&
      output.worker_repository_url == "111122223333.dkr.ecr.us-west-2.amazonaws.com/platform/worker" &&
      length(aws_vpc.tooling) == 0 &&
      length(aws_nat_gateway.public) == 0 &&
      length(aws_vpc_endpoint.dynamodb) == 0 &&
      length(aws_security_group.beacon) == 0 &&
      length(aws_ecr_repository.worker) == 0
    )
    error_message = "Existing subnets must resolve their effective route tables and pass through the customer bindings without creating network resources."
  }
}

run "reject_wrong_account" {
  command = plan
  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "333344445555" }
  }
  expect_failures = [data.aws_caller_identity.current]
}

run "reject_wrong_region" {
  command = plan
  override_data {
    target = data.aws_region.current
    values = { region = "us-east-1" }
  }
  expect_failures = [data.aws_region.current]
}

run "reject_unsupported_partition" {
  command = plan
  override_data {
    target = data.aws_partition.current
    values = { partition = "aws-us-gov" }
  }
  expect_failures = [data.aws_partition.current]
}

run "reject_unavailable_zone" {
  command = plan

  override_data {
    target = data.aws_availability_zones.available
    values = { zone_ids = ["usw2-az2"] }
  }

  expect_failures = [aws_vpc.tooling]
}

run "reject_overlapping_subnets" {
  command = plan

  variables {
    network = {
      managed = {
        availability_zone_id = "usw2-az1"
        vpc_cidr             = "10.70.0.0/24"
        public_subnet_cidr   = "10.70.0.0/25"
        private_subnet_cidr  = "10.70.0.64/26"
      }
    }
  }

  expect_failures = [aws_vpc.tooling]
}

run "reject_public_default_route" {
  command = plan

  variables {
    network = {
      existing = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  override_data {
    target = data.aws_route_table.effective["subnet-0123456789abcdef0"]
    values = {
      routes = [{
        carrier_gateway_id         = ""
        cidr_block                 = "0.0.0.0/0"
        core_network_arn           = ""
        destination_prefix_list_id = ""
        egress_only_gateway_id     = ""
        gateway_id                 = "igw-0123456789abcdef0"
        instance_id                = ""
        ipv6_cidr_block            = ""
        local_gateway_id           = ""
        nat_gateway_id             = ""
        network_interface_id       = ""
        odb_network_arn            = ""
        transit_gateway_id         = ""
        vpc_endpoint_id            = ""
        vpc_peering_connection_id  = ""
      }]
    }
  }
  expect_failures = [data.aws_route_table.effective]
}

run "reject_foreign_security_group" {
  command = plan

  variables {
    network = {
      existing = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  override_data {
    target = data.aws_security_group.existing["sg-0123456789abcdef0"]
    values = { vpc_id = "vpc-11111111111111111" }
  }
  expect_failures = [data.aws_security_group.existing]
}

run "reject_mutable_existing_worker_mirror" {
  command = plan

  variables {
    create_worker_repository = false
  }

  override_data {
    target = data.aws_ecr_repository.worker
    values = { image_tag_mutability = "MUTABLE" }
  }

  expect_failures = [data.aws_ecr_repository.worker]
}
