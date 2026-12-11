locals {
  existing                 = var.network.existing
  existing_subnet_ids      = local.existing == null ? toset([]) : local.existing.subnet_ids
  existing_security_groups = local.existing == null ? toset([]) : local.existing.security_group_ids
}

data "aws_vpc" "existing" {
  count = local.existing == null ? 0 : 1
  id    = local.existing.vpc_id

  lifecycle {
    postcondition {
      condition     = self.owner_id == var.account_id && self.state == "available" && self.enable_dns_support
      error_message = "The existing VPC must belong to the Tooling account, be available, and enable VPC DNS resolution."
    }
  }
}

data "aws_subnet" "existing" {
  for_each = local.existing_subnet_ids
  id       = each.key

  lifecycle {
    postcondition {
      condition = (
        self.vpc_id == local.existing.vpc_id && self.owner_id == var.account_id &&
        self.state == "available" && !self.map_public_ip_on_launch &&
        !self.ipv6_native && self.available_ip_address_count > 0
      )
      error_message = "Existing Beacon subnets must be available private IPv4-capable subnets in the selected VPC and account, with spare IPv4 capacity."
    }
  }
}

data "aws_security_group" "existing" {
  for_each = local.existing_security_groups
  id       = each.key

  lifecycle {
    postcondition {
      condition = (
        self.vpc_id == local.existing.vpc_id &&
        self.arn == "arn:aws:ec2:${var.region}:${var.account_id}:security-group/${each.key}"
      )
      error_message = "All existing security groups must belong to the selected VPC, AWS account and Region."
    }
  }
}

data "aws_route_tables" "explicit" {
  for_each = local.existing_subnet_ids
  vpc_id   = data.aws_subnet.existing[each.key].vpc_id

  filter {
    name   = "association.subnet-id"
    values = [each.key]
  }
}

data "aws_route_table" "effective" {
  for_each = local.existing_subnet_ids

  route_table_id = one(data.aws_route_tables.explicit[each.key].ids) == null ? data.aws_vpc.existing[0].main_route_table_id : one(data.aws_route_tables.explicit[each.key].ids)

  lifecycle {
    postcondition {
      condition     = self.vpc_id == local.existing.vpc_id && self.owner_id == var.account_id
      error_message = "An existing Beacon subnet resolved to a route table outside the selected VPC or AWS account."
    }

    postcondition {
      # An ENI or instance route can be a customer-operated NAT instance.
      # The AWS data source exposes route targets, without active/blackhole state.
      # A functional cold start and worker wake remain required at qualification.
      condition = anytrue([
        for route in self.routes : route.cidr_block == "0.0.0.0/0" && anytrue([
          can(regex("^nat-", route.nat_gateway_id)),
          can(regex("^eni-", route.network_interface_id)),
          can(regex("^i-", route.instance_id)),
          can(regex("^tgw-", route.transit_gateway_id)),
          can(regex("^arn:aws:networkmanager:", route.core_network_arn)),
          can(regex("^vpce-", route.vpc_endpoint_id)),
          can(regex("^vpce-", route.gateway_id)),
        ])
      ])
      error_message = "Each existing Beacon subnet must have a private IPv4 egress route via NAT, a network appliance, or a centralized egress service."
    }
  }
}
