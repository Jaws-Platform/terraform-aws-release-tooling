# Contributing

Run the same checks as CI from a clean checkout. Use Node.js 24, Python 3, OpenTofu 1.13.11 and the AWS provider declared in `versions.tf`.

```sh
npm ci
npm test
scripts/test-modules.sh
```

The module checks validate the runtime and foundation modules and both standalone examples. Mock AWS plans exercise the modules and the offline renderer tests cover the qualification record. Use fictional identifiers in fixtures and keep customer-specific bindings, saved plans and state outside this repository.

### Scopes

| Scope | Covers |
| --- | --- |
| `tooling` | Release runtime and foundation resources, inputs, outputs, examples and tests |
| `commitlint` | Commit-message rules and fixtures |
| `workflows` | CI workflows and Dependabot configuration |
| `repo` | Repository documentation and tooling |
| `deps` | Dependency updates |
| `release` | Release Please configuration and release pull requests |

## Pull requests and releases

Use a one-line Conventional Commit title with one scope, such as `feat(tooling): prepare the release tooling modules`. Fill in the pull request template. The required checks are `commitlint`, `pr-title`, `commitlint-rules` and `module-tests`. [Repository conventions](https://github.com/JWall-Engineering/repository-template/blob/v0.5.0/repository-conventions.md)

Release Please prepares the changelog and version. Merging its reviewed pull request creates the tag. The release workflow uses the organization's GitHub App through the `release` environment restricted to main. Configure the repository and environment using `scripts/apply-repo-settings.sh` when the required check names exist.

The planned registry address is `registry.opentofu.org/jaws-platform/release-tooling/aws`. After the first version is tagged, submit the repository for indexing and verify both the root module and the `modules/foundation` submodule at the exact version. Reinitialize and plan both standalone examples against that registry version, then qualify the same reviewed source with Core before updating a Core module pin.
