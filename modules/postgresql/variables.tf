variable "installation" {
  type = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,39}$", var.installation))
    error_message = "Provide a short lowercase unique installation name."
  }
}

variable "images" {
  type = object({ beacon = string, postgres = string, worker = string })
  validation {
    condition     = alltrue([for image in values(var.images) : can(regex("^[^@]+@sha256:[0-9a-f]{64}$", image))])
    error_message = "Provide all three verified images by manifest digest."
  }
}

variable "network" {
  type = object({
    vpc_id                 = string
    subnets                = set(string)
    egress_security_group  = string
    api_endpoint           = string
    discovery_namespace_id = string
    discovery_domain       = string
  })
}

variable "storage" {
  type = object({
    filesystem_arn     = string
    access_point_arn   = string
    linked_bucket      = string
    fence_bucket       = string
    backup_bucket      = string
    postgres_system_id = string
  })
  validation {
    condition = (
      can(regex("^[1-9][0-9]{0,19}$", var.storage.postgres_system_id)) &&
      startswith(var.storage.access_point_arn, "${var.storage.filesystem_arn}/access-point/") &&
      length(distinct([var.storage.linked_bucket, var.storage.fence_bucket, var.storage.backup_bucket])) == 3
    )
    error_message = "Bind the retained PostgreSQL identity, an access point on the exact filesystem, and three distinct buckets."
  }
}

variable "secrets" {
  type = object({
    database_url_arn  = string
    server_pem_arn    = string
    proxy_secret_arn  = string
    proxy_ca_pem      = string
    proxy_fingerprint = string
  })
  validation {
    condition     = can(regex("^[0-9a-f]{64}$", var.secrets.proxy_fingerprint))
    error_message = "Provide the SHA-256 fingerprint of the exact proxy leaf certificate."
  }
}

variable "proxy_package" {
  type = object({ bucket = string, key = string, version = string, sha256_base64 = string })
  validation {
    condition     = var.proxy_package.version != "" && var.proxy_package.version != "null" && can(regex("^[A-Za-z0-9+/]{43}=$", var.proxy_package.sha256_base64))
    error_message = "Pin the proxy archive by S3 VersionId and SHA-256."
  }
}

variable "projects" {
  type = map(object({
    operators = map(object({ arn = string, roles = set(string), public = optional(bool, false) }))
    publishers = optional(map(object({
      role_id           = string
      role_arn          = string
      source_repository = string
      policy_revision   = string
      public_admission  = optional(bool, false)
    })), {})
  }))
  validation {
    condition = length(var.projects) > 0 && alltrue([for project, config in var.projects :
      can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$", project)) && length(config.operators) > 0 &&
      alltrue([for id, principal in config.operators : can(regex("^AROA[A-Z0-9]{12,28}$", id)) &&
        can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9_+=,.@/-]+$", principal.arn)) &&
      length(principal.roles) > 0 && length(setsubtract(principal.roles, ["reader", "submitter", "canceller", "issuer", "canary_operator"])) == 0]) &&
      alltrue([for deployment, publisher in config.publishers :
        can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$", deployment)) &&
        can(regex("^AROA[A-Z0-9]{12,28}$", publisher.role_id)) &&
        can(regex("^arn:aws:iam::[0-9]{12}:role/[A-Za-z0-9_+=,.@/-]+$", publisher.role_arn)) &&
        can(regex("^[0-9]{12}[.]dkr[.]ecr[.][a-z0-9-]+[.]amazonaws[.]com/[a-z0-9]+([._/-][a-z0-9]+)*$", publisher.source_repository)) &&
        try(split(":", publisher.role_arn)[4] == split(".", publisher.source_repository)[0], false) &&
        can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$", publisher.policy_revision))
      ])
    ])
    error_message = "Bind exact operator role IDs and each CI publisher role to an enrolled source repository and policy revision."
  }
}

variable "runtime_count" {
  type    = number
  default = 0
  validation {
    condition     = contains([0, 1], var.runtime_count)
    error_message = "The owner may start at most one PostgreSQL-backed task."
  }
}

variable "canary" {
  description = "Optional, separately approved one-operation qualification binding. Keep worker_version unset for zero-concurrency staging."
  type = object({
    project            = string
    run_id             = string
    request_id         = string
    function_arn       = string
    alias              = string
    provider_role_arn  = string
    issuer_key_arn     = string
    issuer_public_key  = string
    marker_bucket      = string
    worker_version     = optional(string)
    worker_concurrency = optional(number, 0)
  })
  default = null
  validation {
    condition = var.canary == null ? true : (
      alltrue([for label in [var.canary.project, var.canary.run_id, var.canary.request_id] :
        can(regex("^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$", label))
      ]) &&
      can(regex("^[A-Za-z][A-Za-z0-9_-]{0,127}$", var.canary.alias)) &&
      can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.canary.marker_bucket)) &&
      can(regex("^[A-Za-z0-9+/]+={0,2}$", var.canary.issuer_public_key)) &&
      (var.canary.worker_version == null ? var.canary.worker_concurrency == 0 : can(regex("^[1-9][0-9]*$", var.canary.worker_version))) &&
      contains([0, 1], var.canary.worker_concurrency)
    )
    error_message = "Canary requires a named run, exact target and signer inputs, and zero concurrency before a numbered Worker is pinned."
  }
}

variable "ssm_qualifications" {
  description = "Optional single-target offline CI qualification routes. Stage each Worker at zero concurrency, then enable its exact reviewed published version."
  type = map(object({
    deployment = string
    account_id = string
    target = object({
      region           = string
      instance_id      = string
      deployment_role  = string
      observe_document = object({ arn = string, version = string, sha256 = string })
      apply_document   = object({ arn = string, version = string, sha256 = string })
    })
    smoke_document = object({ arn = string, version = string, sha256 = string })
    worker_version = optional(string)
    enabled        = optional(bool, false)
  }))
  default = {}
  validation {
    condition = alltrue([for route in values(var.ssm_qualifications) :
      can(regex("^[0-9]{12}$", route.account_id)) &&
      can(regex("^[a-z][a-z0-9-]+-[0-9]+$", route.target.region)) &&
      can(regex("^i-([0-9a-f]{8}|[0-9a-f]{17})$", route.target.instance_id)) &&
      can(regex("^arn:aws:iam::${route.account_id}:role/[A-Za-z0-9_+=,.@/-]+$", route.target.deployment_role)) &&
      length(distinct([route.target.observe_document.arn, route.target.apply_document.arn, route.smoke_document.arn])) == 3 &&
      alltrue([for document in [route.target.observe_document, route.target.apply_document, route.smoke_document] :
        can(regex("^arn:aws:ssm:${route.target.region}:${route.account_id}:document/[A-Za-z0-9_.-]{3,128}$", document.arn)) &&
        can(regex("^[1-9][0-9]*$", document.version)) && can(regex("^[0-9a-f]{64}$", document.sha256))
      ]) &&
      (route.worker_version == null ? !route.enabled : can(regex("^[1-9][0-9]{0,15}$", route.worker_version)))
    ])
    error_message = "An SSM qualification requires one dedicated account and instance, three exact document pins, and a reviewed numeric Worker version before activation."
  }
}

variable "releases" {
  description = "Releases that Beacon takes through a pipeline: the text that jaws core enrollment printed, and the reviewed Worker version of each deployment to activate. Leave a version out to stage its Worker."
  type = object({
    enrollment      = string
    worker_versions = optional(map(map(string)), {})
  })
  default = null
  validation {
    condition = var.releases == null ? true : try(alltrue(flatten([
      for project, deployments in jsondecode(var.releases.enrollment) : [for deployment, entry in deployments : [
        entry.beacon.enrollment_digest == "sha256:${sha256(entry.worker_enrollment)}",
        jsondecode(entry.worker_enrollment).project == project,
        jsondecode(entry.worker_enrollment).deployment == deployment,
        length(jsondecode(entry.worker_enrollment).stages) > 0,
        length(entry.worker_enrollment) <= 3500,
      ]]
    ])), false)
    error_message = "Pass the unchanged output of jaws core enrollment. Each digest must cover the Worker's configuration beside it."
  }
  validation {
    condition = var.releases == null ? true : try(alltrue(flatten([
      for project, versions in var.releases.worker_versions : [for deployment, version in versions :
        can(regex("^[1-9][0-9]{0,15}$", version)) && can(jsondecode(var.releases.enrollment)[project][deployment].beacon)
      ]
    ])), false)
    error_message = "Name a published Worker version, as a number, only for a deployment in the enrollment."
  }
}
