terraform {
  required_version = "~> 1.13.0"
  required_providers {
    railway = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
    graphql = { source = "sullivtr/graphql", version = "= 2.6.2" }
  }
  backend "s3" { use_lockfile = true }
}

provider "graphql" {
  url     = "https://backboard.railway.app/graphql/v2"
  headers = { "Project-Access-Token" = var.credential.token }
}
