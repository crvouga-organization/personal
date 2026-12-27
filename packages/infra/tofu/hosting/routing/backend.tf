terraform {
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "routing" { passphrase = var.routing_key }
    method "aes_gcm" "routing" { keys = key_provider.pbkdf2.routing }
    state {
      method   = method.aes_gcm.routing
      enforced = true
    }
    plan {
      method   = method.aes_gcm.routing
      enforced = true
    }
  }
}
