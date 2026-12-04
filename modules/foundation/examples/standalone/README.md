# Standalone foundation plan

Supply `account_id`, `region`, and the physical `availability_zone_id` for the selected tooling account. This example declares the managed gateway network and private worker registry. Set its network CIDRs and resource names to your reviewed values.

Run `tofu init`, `tofu validate` and `tofu plan` with the approved AWS session. The outputs bind the private subnets, security groups and worker repository to your runtime installation. For the indexed release, set the module source to `registry.opentofu.org/jaws-platform/release-tooling/aws//modules/foundation` and choose the exact reviewed version.
