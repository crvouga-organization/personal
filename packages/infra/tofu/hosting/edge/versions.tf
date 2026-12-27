terraform {
  required_version = "~> 1.13.0"
  required_providers {
    cloudflare   = { source = "cloudflare/cloudflare", version = "= 5.26.0" }
    digitalocean = { source = "digitalocean/digitalocean", version = "= 2.115.0" }
  }
  backend "s3" { use_lockfile = true }
}

provider "cloudflare" {}
provider "digitalocean" {}
