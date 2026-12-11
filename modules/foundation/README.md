# Release Tooling foundation

Prepare network and same-Region private ECR inputs for the parent release-tooling module. The calling root supplies its AWS provider, backend, and reviewed-plan process. This module supports OpenTofu 1.13.11 and AWS provider 6.73.0 in the commercial AWS partition.

## Plan a managed gateway network

The [standalone example](examples/standalone) declares one zonal public NAT gateway and Elastic IP. The new VPC has a private subnet and a public NAT subnet in the selected Availability Zone. The private route points at the NAT gateway. The public route points at the internet gateway. Beacon receives a security group for outbound IPv4 HTTPS. A DynamoDB gateway endpoint permits only the named Beacon task role to query the named release table.

Supply the expected account, Region and an available Availability Zone ID. From the example directory, use `tofu init`, `tofu validate`, and `tofu plan`. Use the same reviewed account and Region for your runtime root. Provider credentials should come from the caller's approved AWS session.

## Bind an existing network

Set `network.existing` instead of `network.managed`. Bind the exact customer-owned VPC, private subnets, and security groups.

```hcl
network = {
  existing = {
    vpc_id             = "vpc-0123456789abcdef0"
    subnet_ids         = ["subnet-0123456789abcdef0"]
    security_group_ids = ["sg-0123456789abcdef0"]
  }
}
```

Existing mode reads the bound VPC, subnets, groups and effective route tables. It requires VPC DNS support, available IPv4 capacity, no automatic public IP on the bound subnets, and a private IPv4 default route in each subnet. The route can point to a customer-operated NAT gateway or NAT instance, a forwarding network interface, or a supported centralized egress path. A subnet without an explicit route-table association uses the VPC's main table. Review group rules, endpoint policies and the route target in the customer account. The AWS provider's route-table data source reports the target and omits active or blackhole state.

Complete a cold start from the exact Beacon digest and observe the worker wake from the bound private network. Use the same end-to-end check for both modes. It verifies routing, DNS, and effective access to AWS APIs under the task role. Existing mode leaves ownership and operations of network resources with the customer.

## Inputs

| Input | Use |
| --- | --- |
| `account_id`, `region` | Exact account and Region expected from the authenticated caller. |
| `name` | Prefix for the managed network and Beacon security group names. |
| `network.managed` | `availability_zone_id`, `vpc_cidr`, `public_subnet_cidr`, `private_subnet_cidr`, and optional `zone_label` for display names, defaulting to `a`. |
| `network.existing` | `vpc_id`, `subnet_ids` and `security_group_ids`. Choose one network object. |
| `beacon_role_name`, `release_table_name` | Scope of the managed DynamoDB endpoint policy. Use the Beacon role name at IAM path `/`. |
| `worker_repository_name` | Path of the private regional Worker image repository. |
| `create_worker_repository` | Defaults to `true`. Set `false` to verify and use an existing immutable repository in the same account and Region. |
| `tags` | Optional map of resource tags. |

The created repository uses immutable tags, AES256 encryption and scan on push. Review owner access and scanning settings for a reused repository. Mirror the Worker by digest and compare the raw source and destination manifests before using the private reference. Review the foundation plan whenever changing a recorded binding. The created VPC and mirror have lifecycle guards against implicit destruction.

## Outputs

| Output | Use |
| --- | --- |
| `vpc_id`, `subnet_ids`, `security_group_ids` | Verified network inputs for the runtime root. |
| `worker_repository_arn`, `worker_repository_url` | Exact scoped repository identity and URL before a tag or digest is appended. |
| `network_mode` | `managed` or `existing`. |
| `qualification_required` | True. Installation must separately complete its functional check. |

Run `tofu fmt -check -recursive`, `tofu validate` and `tofu test` from this submodule after initializing its provider. Tests use a mocked AWS provider.
