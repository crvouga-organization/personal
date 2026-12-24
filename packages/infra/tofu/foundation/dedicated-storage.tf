# Dedicated object stores for other services are no longer managed here.
output "dedicated_object_store_keys" {
  sensitive = true
  value     = {}
}
