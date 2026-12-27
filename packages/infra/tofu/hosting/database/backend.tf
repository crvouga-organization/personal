terraform {
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "database" { passphrase = var.database_key }
    method "aes_gcm" "database" { keys = key_provider.pbkdf2.database }
    state {
      method   = method.aes_gcm.database
      enforced = true
    }
    plan {
      method   = method.aes_gcm.database
      enforced = true
    }
  }
}
