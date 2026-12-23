# One application repository's hosting, planned from its own platform.json.
# The platform's reusable app workflow runs this root with that repository's
# manifest and a state of its own; nothing here names an application.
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

# The workflow's own Vault login (VAULT_ADDR, VAULT_TOKEN): it reads the
# platform documents and this repository's documents, and nothing else.
provider "vault" {
  skip_child_token = true
}

locals {
  deployer = data.vault_kv_secret_v2.deployer.data
  # Identifiers, not credentials: they appear in plans and outputs.
  facts = { for key in [
    "RAILWAY_PROJECT_ID", "RAILWAY_ENVIRONMENT_ID", "RAILWAY_REGION", "PRIMARY_ZONE", "ZONES",
    "IMAGE_REPOSITORY_PREFIX", "POSTGRES_ORGANIZATION", "POSTGRES_DATABASE", "POSTGRES_BRANCH",
  ] : key => nonsensitive(local.deployer[key]) }
}

provider "railway" { token = local.deployer["RAILWAY_TOKEN"] }
provider "graphql" {
  url     = "https://backboard.railway.app/graphql/v2"
  headers = { Authorization = "Bearer ${local.deployer["RAILWAY_TOKEN"]}" }
}
provider "cloudflare" { api_token = local.deployer["CLOUDFLARE_API_TOKEN"] }
provider "planetscale" {
  service_token_id = local.deployer["PLANETSCALE_SERVICE_TOKEN_ID"]
  service_token    = local.deployer["PLANETSCALE_SERVICE_TOKEN"]
}
