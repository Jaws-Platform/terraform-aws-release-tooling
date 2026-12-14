# Paused PostgreSQL Tooling

This module defines the first paused Beacon installation. One private 0.25 vCPU and 1 GiB ARM64 Fargate task contains Beacon and PostgreSQL. PostgreSQL listens on loopback and opens only the supplied S3 Files access point. A private REST API uses AWS IAM authorization and forwards requests through a Lambda proxy to the task over mutual TLS. The project Worker uses SigV4 to read its own project.

The ECS desired count defaults to zero. Project Worker concurrency is zero and the task cannot invoke Lambda. The private API rejects claims and reports. Workers have no workload permissions. Use a separate change for live dispatch after installation acceptance.

## Installation bindings

- Supply a Tooling VPC with reachable private subnets, an `execute-api` interface endpoint with private DNS, a private Cloud Map namespace, and approved HTTPS egress. The shared egress security group must have no inbound rules. Configure access to Secrets Manager, S3, ECR, CloudWatch Logs and the S3 Files mount targets. Price the full path before apply. The JWall budget assumes reusable egress.
- Pin Beacon, the guarded PostgreSQL image, and Worker to verified Linux ARM64 manifests in the Tooling account’s private ECR. Package `proxy.py` at the root of `proxy.zip` and pin its S3 VersionId and base64 SHA-256. Review the generated deployment plan and use the caller’s protected, locked infrastructure state.
- Supply the retained filesystem and its access point, the expected database system identifier, and distinct linked, fence and backup buckets. Use versioned encrypted buckets with blocked public access. Give the human recovery principal independent reads of backup and WAL versions. Prevent the task from changing or deleting backup history, writer grants, bucket policies or lifecycle policies. In the filesystem policy, restrict mount access to the exact approved task and bootstrap roles and access point.
- Set the database URL secret to the `beacon_runtime` role on `127.0.0.1`. Supply a server PEM with the private Cloud Map hostname, the proxy client CA and exact leaf SHA-256 fingerprint. Store `server_ca` and `client_pem` in the proxy Secrets Manager JSON. Only the proxy role reads its client private key. The task receives its own server key and database login.
- Map operator IAM roles by both ARN and the unique `RoleId`. Each registered principal needs only its intended API scope. Deny client principals direct Lambda invocation of the proxy and access to its role, configuration, certificate and secrets. Check existing identity policies and permission boundaries. An IAM principal that can invoke the proxy directly can submit a fabricated gateway event, so no arrival from a client role is allowed. The module denies direct proxy invocation to the Worker and task roles.

## Private API route upgrades

The private REST API declares the supported operation methods explicitly. Project and operation IDs are individual path parameters. The proxy Lambda invocation policy is scoped to this REST API, stage, HTTP method and operation route. The VPC endpoint, REST API policy and Beacon project grants still authorize the signed caller.

When upgrading an installed API, review the method and integration changes, a new deployment for the existing stage, and the replacement invocation permissions. Verify signed reads and the enrolled Worker's claim and report paths. Keep the prior module revision and invocation policy available for recovery.

## Hosted CI release submission

Set `public_admission = true` on the exact entry in `projects[project].publishers[deployment]` to accept release requests from hosted CI. Leave it unset for a private-only publisher. Deployments that share an IAM role must agree on this setting because the public route authenticates the role at the project boundary. Once enabled, `public_beacon_api` supplies the execution ARN and stage to the CI publisher module. When enrolling from scratch, create the role against the private endpoint first, bind its immutable role ID here, then update the role and CI binding to the public endpoint.

The regional API exposes `POST /v1/projects/{project}/operations` for each opted-in project, and for a project with a [release](#releases-through-a-pipeline) the routes to read and decide. API Gateway requires AWS IAM authentication and allows only the enrolled public publisher roles for that project, and for a release its public operators. The existing Lambda proxy verifies the gateway and forwards the verified IAM principal over mutual TLS. Beacon checks the original project, role ID, deployment, repository and policy revision and returns the durable operation ID. The task and Worker routes remain private. The public entry point adds no always-on compute.

## Owner bootstrap and recovery

1. With ECS desired count zero, bootstrap the reviewed PostgreSQL image in a one-off private task using the exact empty mount, separate owner credentials, `BEACON_STORAGE_MODE=bootstrap`, and a new writer grant. Save the database identity and bootstrap results in protected receipts. The service only uses `reopen` and refuses startup if the mount, installation marker or PostgreSQL identity differs.
2. The PostgreSQL image claims `<installation>/writer.json` with `If-None-Match: *`. The runtime can create but cannot remove a grant. Stop the old task and positively verify it and any one-off writers have stopped before the owner clears the current grant. Preserve previous object versions. Losing the current task pauses service until the owner performs this step. A single ECS desired count alone is insufficient.
3. Take and independently verify a protected base backup. The task archives WAL every five minutes when active, using conditional creates and versioning in a separate bucket. Confirm WAL replay and provider reconciliation from independently read backups before relying on the 15-minute state-loss and two-hour verified-dispatch targets. Keep the service paused during recovery.
4. Start one task when the owner-approved bindings have passed. Exercise authenticated admission, status and cancellation, wrong-project reads, a direct proxy invocation denial, and the wrong TLS peer. Confirm claims and reports return `dispatch_paused`. Compare image digests, mount and database identity, and prove an overlapping writer loses the S3 conditional grant. The normal plan leaves the Worker disabled.

## One-operation canary

The optional `canary` object stages a separate qualification route. Leave
`worker_version` unset and `worker_concurrency` at zero to publish and inspect
the Worker. Bind its observed numbered version and install the candidate Beacon
with zero concurrency first. If the paired task changes, stage its replacement
under the existing owner-controlled stop and writer-grant procedure. Arming
sets `worker_concurrency=1` for the pinned project version while keeping the
general dispatch flag false. The proxy integration accepts stage-scoped POST
during staging so an enrolled submitter can admit the fixture operation at zero
concurrency. The API explicitly denies the dedicated wake principal at that
stage. Return concurrency to zero to close the wake, claim and report IAM
paths. No schedule or event source is created.

Bind one project operator with only `canary_operator`. The existing account
owner must separately plan the endpoint policy and signed client roles.
The dedicated operator gets the canary wake route. The project Worker gets the
canary claim and report routes and may assume only the bound provider role
during the armed window. Keep that role time-bounded and restrict it to alias
read and update for the otherwise isolated fixture function and configuration
read for the exact numbered candidate. Configure an independently protected
marker bucket whose policy allows the Beacon role to conditionally create only
this run's two marker keys and disallows their replacement or deletion for the
recovery window. The exact issuer key policy, provider trust, fixture function,
versions, base revision and final plan approval are supplied by the caller.

## Private SSM qualification

An optional `ssm_qualifications` entry binds one CI deployment to a separate
workload account, its stage-local registry, one managed instance and three
pinned SSM documents. The workload role and target must already be
enrolled. Each document pin uses the AWS-generated SHA-256 and its numeric
version. An offline predecessor must be available on the target.

Stage with `enabled = false` and record the resulting `ssm_worker_versions`
value and the exact binding. The staged Worker has no provider authority or
concurrency. Activate in a separate reviewed plan with that exact
`worker_version` and `enabled = true`. The active controller can wake only
the recorded Worker version. That Worker can use its project's claim/report
routes and assume only the bound deployment role. The workload role still
needs trust and permissions scoped to that instance and those documents.
Enroll the exact publisher and Worker methods in the VPC endpoint policy
managed by the network owner. Review any existing PostgreSQL writer handoff
separately before applying runtime task changes.

## Releases through a pipeline

`releases` installs the deployments whose releases Beacon takes through the stages of their pipeline. The owner's guide in JAWS Core, `docs/releases.md`, explains how to write the targets and make an approver's key.

```hcl
releases = {
  enrollment = file("${path.module}/enrollment.json") # printed by jaws core enrollment
  worker_versions = {
    catalog-api = { release = "7" } # leave it out to stage the Worker
  }
}
```

Each deployment gets a Worker function of its own. All of a project's functions share the project's one Worker role. That role holds the network permissions that Lambda needs to connect a function to the VPC, and denies them to the code of these functions.

Before you begin:

- **Images.** Use a Beacon newer than v0.13.0, the PostgreSQL image of the same Beacon release, and a Worker newer than v0.11.0. The PostgreSQL image adds the tables for releases, and Beacon refuses to start with `releases` without them.
- **Proxy.** Package and pin `proxy.py` of this module version in `proxy_package`. An earlier proxy answers 404 to `retry` and to the public routes below.
- **VPC endpoint policy.** If its owner limits it, add the project's Worker role with `GET /operations/*` and `POST /operations/*/claim` and `/report`.

1. **Stage.** Apply with the enrollment alone. This publishes each Worker version at zero concurrency and without authority, and Beacon does not know the deployment yet.
2. **Review.** Read `release_worker_versions`, and compare the enrollment with your files.
3. **Activate.** Name the version in `worker_versions` and apply again. Beacon gets the deployment's entry and may wake that version alone. The Worker may claim and report for its project, and may assume the role of each stage in its enrollment. This changes Beacon's task, so follow the writer handoff under [Owner bootstrap and recovery](#owner-bootstrap-and-recovery).

**To change an enrollment or the Worker image,** finish or cancel open releases, remove the deployment from `worker_versions` and apply. Then stage, review and activate again. `images.worker` is shared, so a new image needs this for every active deployment. If you leave the old version named, the plan looks right and the apply fails once the new version is published: Beacon then keeps its earlier configuration, but the Worker's role already reaches only the stages of the new enrollment. Name the new version, or go back to the earlier enrollment.

**To turn a deployment off,** finish or cancel its releases, remove it from `worker_versions` and apply.

**To stop a Worker at once,** set its reserved concurrency to zero by hand: nothing new begins, and a host finishes what it has already begun. The next apply sets it back, so also remove the version.

Each stage's role lives in its workload account. It must trust the project's Worker role, and allow `ssm:SendCommand` on the stage's documents and instance, `ssm:GetCommandInvocation`, and `ecr:DescribeImages` on its repository. The publisher of a deployment must push to the first stage's repository. A project with a release cannot also have an SSM qualification or the canary.

### Decide from outside the Tooling network

Set `public = true` on an operator to let it look after releases over the public API. It reaches only the routes that its roles need, and only in projects with a release:

| Route | Callers |
| --- | --- |
| `POST /operations` | Publishers with `public_admission` |
| `GET /operations/ID` | Those publishers, and public operators with `reader` |
| `POST /operations/ID/approval` | Public operators with `issuer` |
| `POST /operations/ID/cancel` and `/retry` | Public operators with `canceller` |

Every other caller and route is refused, and API Gateway authenticates each call with IAM. The Worker's routes, the events and the list stay private. An approval still needs the approver's signature, which the Worker checks with a key that Beacon does not have.

The operator's role also needs `execute-api:Invoke` on these routes in its own policy if it lives in another account. The `ci-publisher` module gives a publisher what it needs.
