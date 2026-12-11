# AWS release tooling

This OpenTofu module installs one Linux x86_64 Beacon task on ECS Fargate, a protected DynamoDB release table, and an image-based Lambda worker for each supplied project. Use the [foundation submodule](modules/foundation) to provision a worker registry and a private network, or supply a verified network and image from your own tooling account. The caller configures the AWS provider and owns the state backend. The [standalone example](examples/standalone) runs without Core.

For the paired Fargate task, private IAM API, and paused PostgreSQL-backed Worker, see [PostgreSQL Tooling](modules/postgresql/README.md).

## Requirements

- OpenTofu 1.13.11 and AWS provider 6.73.0.
- A provider authenticated to the selected commercial AWS account and Region. Set `allowed_account_ids` in the calling root as well as passing `tooling_account` here.
- Private Fargate subnets and security groups in one VPC. The task receives no public IP. Verify outbound connectivity from those subnets to the services the configuration uses, including ECR Public if using the public Beacon image.
- Beacon and Worker image digests verified by the installer. Worker uses private ECR in the function's Region. Grant the install principal and Lambda image retrieval for the exact repository. [AWS Lambda image requirements](https://docs.aws.amazon.com/lambda/latest/dg/images-create.html)

## Inputs

| Input | Meaning |
| --- | --- |
| `tooling_account`, `region` | Expected account and Region, checked against the provider. |
| `subnet_ids`, `security_group_ids` | Verified IDs for Beacon's network attachment. |
| `cluster_name`, `service_name`, `table_name` | Explicit cluster, ECS service and task family, and release table names. |
| `task_execution_role_name`, `beacon_role_name` | Distinct IAM roles for image pull and task permissions. |
| `beacon_image`, `worker_image` | Complete ECR image URIs pinned by digest. Beacon may use ECR Public. |
| `projects` | Map of project labels to `function_name` and `role_name`. Supply a release project or the isolated qualification worker. |
| `qualification` | Optional object with `project_name`, `function_name`, `role_name`, `queue_name`, `audit_bucket_name`, `trail_name` and literal `audit_prefix`. |
| `permissions_boundaries` | Existing IAM policy ARNs in the tooling account. `task_execution` and `beacon` are optional strings and `workers` maps project labels to ARNs. |

Beacon can query the configured partitions and invoke their exact function ARNs. Ordinary workers can read their own partition. The caller manages any additional authority and dependencies for regular release admission and deployment.

## Isolated wake qualification

Choose a separate project label and a same-account private Worker image. Supply boundaries for Beacon, task execution, and the qualification worker. Each boundary must permit its corresponding scoped identity policy. The task execution role writes only its configured log stream and, for a private Beacon image, can pull from the exact image repository. Beacon queries the selected partitions and invokes only their named workers. The qualification worker reads only its partition, updates only its progress attributes, reads its exact image repository, writes its log streams, and sends successful invocation receipts to its configured queue. The module gives it no deployment role or authority for other partitions.

The task and worker log groups retain logs for 30 days. The encrypted queue retains successful receipts for seven days. Use an account-regional audit bucket name ending in `-<account>-<region>-an`. The private bucket retains audit events for 90 days. A regional CloudTrail selects Lambda `Invoke` data events for only the qualification function and binds S3 delivery to the exact trail. The module creates the trail with logging disabled. After apply, use a scoped operator to read the installed selectors and confirm they match the planned function, start logging on the exact trail ARN, and verify its status before seeding the check. [Pinned provider create order](https://github.com/hashicorp/terraform-provider-aws/blob/v6.73.0/internal/service/cloudtrail/trail.go#L338-L352)

Use a separate preauthorized check operator and an isolated partition without an active deployment policy. Verify the running task's exact image digest and Lambda's resolved private image digest. Seed a controlled due release, correlate the task role invocation and receipt with its recorded hold for missing policy, then conditionally clear the schedule. Keep check records, state, actual plans and case-specific inputs in the caller's private workspace. [Qualification procedure and offline renderer](examples/qualified)

## Outputs

The module returns `release_table_name`, `release_table_arn`, `worker_function_arns` by project, `beacon_cluster_name` and `beacon_service_name`. The optional `qualification` output includes the exact project, function, receipt queue, audit trail, bucket, prefix and log group identifiers.

## Verification

Run `tofu init -backend=false`, `tofu validate`, and `tofu test` from the module root. The tests use a mock AWS provider and create no AWS infrastructure. When adopting an existing installation, review each state address move against a recoverable copy of the original state before applying any migration.
