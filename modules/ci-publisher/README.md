# Enroll a CI image publisher

Use this module in the AWS account where the first stage pulls its images. Supply that account's existing AWS GitHub OIDC provider and the exact immutable GitHub repository subject for a protected branch, tag or environment, for example `repo:example-org@123/example@456:environment:release`. Set the corresponding ref or environment protections in GitHub. The module binds an existing immutable ECR repository by default. Set `create_repository = true` to provision one.

Pass the private Beacon execution ARN and stage from the existing Tooling API. The publisher can obtain a regional ECR token, manipulate manifests and layers only in the entry repository, and make the exact project admission POST. The output `ci_binding` supplies the non-secret input for the corresponding JAWS CI action. Enter `beacon_publisher` under the protected Tooling project's `publishers` map, keyed by deployment name. The Tooling owner binds it only after reviewing the exact publisher role ID and source repository. Review the customer's VPC endpoint policy separately if it limits invoking principals.

This enrolls publishing and admission. The Worker and approval roles are separate. A paused Beacon records the publication and retains the dispatch hold.
