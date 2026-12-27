terraform {
  backend "local" {}
  encryption {
    key_provider "pbkdf2" "apex" { passphrase = var.apex_passphrase }
    method "aes_gcm" "apex" { keys = key_provider.pbkdf2.apex }
    state {
      method   = method.aes_gcm.apex
      enforced = true
    }
    plan {
      method   = method.aes_gcm.apex
      enforced = true
    }
  }
}
