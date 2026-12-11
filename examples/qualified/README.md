# Verify an isolated qualification wake

Use this procedure after applying a reviewed runtime plan with `qualification` enabled and Worker v0.1.0 mirrored by digest. Set the AWS CLI Region and use scoped profiles. The installer verifies and starts the trail. The check operator reads evidence, seeds the exact qualification partition and clears the check schedule. Copy the module's `qualification` output and the release table and Beacon identifiers from the applied state. Store commands and receipts in a private directory created with `umask 077`.

## Verify egress, images and audit scope

1. Verify the active CLI account and Region first. Inspect the ECS service's running task and container, including `taskArn`, `taskDefinitionArn`, `image` and `imageDigest`. Read the task definition's `taskRoleArn` and verify the chosen Beacon digest.
2. Read the exact Lambda with `lambda get-function`. Verify its function ARN, `Code.ResolvedImageUri` against the private mirrored Worker digest, and the same project and table in its environment.
3. Read `cloudtrail get-trail` and `get-event-selectors` for the exact trail ARN. Verify the bucket and key prefix, regional trail, log file validation, no basic selectors and exactly one advanced selector whose fields are `eventCategory=Data`, `eventName=Invoke`, `resources.type=AWS::Lambda::Function`, and `resources.ARN=<qualification function ARN>`. Each field uses `Equals` with a single value. After verifying the selectors, use `cloudtrail start-logging --name "$trail_arn"` if the trail is stopped. Confirm `IsLogging` with `get-trail-status`. Retain the selector and status readbacks for the check.
4. Make a strongly consistent DynamoDB `GetItem` for the qualification project with sort key `policy`. Require it to be absent. Use the approved qualification path with no deployment policy, workload rollout, or direct invocation of the worker.

## Render and run the check

The offline renderer uses the Worker v0.1.0 JSON record and ID format. Each ID binds the exact project and unique request ID, and the item has no deployment authority. Use the exact module outputs in the variables below. Run with the separate check operator profile.

```sh
request_id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
due_at="$(date +%s)"
python3 "$example_dir/render_check.py" seed \
  --table "$release_table" --project "$qualification_project" \
  --request-id "$request_id" --due-at "$due_at" > seed.json
jq -e '.put_item' seed.json > put-item.json
jq -e '.put_item.Item | {project, release_id}' seed.json > key.json
aws dynamodb put-item --cli-input-json file://put-item.json
```

The conditional put protects any existing row with the same key. If the result is uncertain, read the exact row before retrying and reconcile it against the original input.

Read the result queue using `sqs receive-message` for the exact queue URL. Save the successful destination record, including `requestContext.functionArn`, `requestContext.requestId`, `requestPayload.project`, `requestPayload.release_id`, and `responsePayload`. Require the matching project and release ID and a response of `held` with reason `active policy does not match admission`.

Read the delivered CloudTrail records in the approved audit prefix. Require the isolated check window to show successful `Invoke` from the identified Beacon task role to that function in this Region. Match the role's session and task context to the observed ECS task. Use the destination and DynamoDB receipts to bind the project and release ID to the Worker result.

## Clear the exact scheduled check

Keep a strongly consistent row read showing the expected hold and advanced version. The offline cleanup renderer checks its project, release ID, original admission and attempt. Its update applies only to the exact version, attempt and scheduled timestamp observed, removes the schedule and increments the version. The increment also prevents a worker that read the old version from restoring the schedule.

```sh
aws dynamodb get-item --table-name "$release_table" \
  --key file://key.json --consistent-read > held.json
python3 "$example_dir/render_check.py" clear \
  --seed seed.json --observed held.json > clear.json
aws dynamodb update-item --cli-input-json file://clear.json
aws dynamodb get-item --table-name "$release_table" \
  --key file://key.json --consistent-read > cleared.json
```

On conditional failure, re-read the original key and review the new version before rendering another update. If it is already unscheduled, keep the final readback. Confirm the last row has the same hold and admission, an advanced version, and no `next_check_at`. Retain the review, ECS and Lambda readbacks, seeded item, task-attributed invocation, Worker receipt, and final row together.
