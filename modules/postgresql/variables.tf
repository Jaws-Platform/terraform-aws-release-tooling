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
    operators = map(object({ arn = string, roles = set(string) }))
    publishers = optional(map(object({
      role_id           = string
      role_arn          = string
      source_repository = string
      policy_revision   = string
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
