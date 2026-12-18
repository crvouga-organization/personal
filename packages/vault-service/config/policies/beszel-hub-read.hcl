# Worker token for ms-a2-1: the same read access as personal-read. The Beszel
# hub reads secret/beszel/tunnel with the operator's own Vault session, so this
# token no longer grants it. The policy keeps its name because a vault_token's
# policies cannot change without reissuing the token on a live machine.
path "secret/data/personal/+" {
  capabilities = ["read"]
}

path "secret/metadata/personal/+" {
  capabilities = ["list", "read"]
}

# Periodic tokens must look themselves up (vault login) and renew themselves
# (personal-worker-auth timer); they are issued without the default policy.
path "auth/token/lookup-self" {
  capabilities = ["read"]
}

path "auth/token/renew-self" {
  capabilities = ["update"]
}
