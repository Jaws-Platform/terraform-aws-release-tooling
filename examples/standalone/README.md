# Standalone release tooling

Supply the expected `tooling_account` and `region`, verified private `subnet_ids` and `security_group_ids`, and complete `beacon_image` and `worker_image` references pinned by digest. Worker comes from a private ECR repository in the selected Region. The chosen account must authorize creation and image retrieval.

The example uses local state. Configure a protected backend in your installation root. Run `tofu init`, `tofu validate` and `tofu plan` from this directory, using private variable inputs and the selected AWS provider credentials. Review the plan against the intended account, network, digests and named resources before apply.

For the indexed release, set the module source to `registry.opentofu.org/jaws-platform/release-tooling/aws` and choose the exact reviewed version.
