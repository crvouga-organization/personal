variable "state_passphrase" {
  type      = string
  sensitive = true
  nullable  = false
  validation {
    condition     = length(trimspace(var.state_passphrase)) >= 32
    error_message = "Use at least 32 characters."
  }
}

terraform {
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "project" { passphrase = var.state_passphrase }
    method "aes_gcm" "project" { keys = key_provider.pbkdf2.project }
    state {
      method   = method.aes_gcm.project
      enforced = true
    }
    plan {
      method   = method.aes_gcm.project
      enforced = true
    }
  }
}
