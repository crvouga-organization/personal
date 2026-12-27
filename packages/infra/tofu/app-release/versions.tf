# Temporary operator root for a reviewed transfer of an existing public hostname.
terraform {
  required_version = "~> 1.13.0"
  required_providers {
    railway     = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
    graphql     = { source = "sullivtr/graphql", version = "= 2.6.2" }
    cloudflare  = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
    vault       = { source = "hashicorp/vault", version = "= 5.12.0" }
    planetscale = { source = "planetscale/planetscale", version = "= 1.12.0" }
  }
  backend "s3" {}
  encryption {
    key_provider "pbkdf2" "state" { passphrase = var.state_passphrase }
    method "aes_gcm" "state" { keys = key_provider.pbkdf2.state }
    state {
      method   = method.aes_gcm.state
      enforced = true
    }
    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}

# The operator authenticates directly. No project receives provider tokens.
variable "railway_token" {
  type      = string
  sensitive = true
  validation {
    condition = (
      length(trimspace(var.railway_token)) > 0 && length(var.state_passphrase) >= 32 &&
      length(var.repository) > 0 && length(try(var.manifest.services, {})) == 1 &&
      alltrue([for service in try(var.manifest.services, {}) :
        try(length(service.hostname), 0) > 0 && try(length(service.aliases), 0) == 0
      ])
    )
    error_message = "Release requires an authenticated operator and one public service without aliases."
  }
}

provider "railway" { token = var.railway_token }
provider "cloudflare" {}
