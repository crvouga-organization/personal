variable "domain_id" { type = string }
variable "hostname" { type = string }
variable "port" { type = number }

resource "railway_custom_domain" "this" {
  domain         = var.hostname
  environment_id = var.environment_id
  service_id     = railway_service.this.id
  target_port    = var.port
  lifecycle {
    prevent_destroy = true
    postcondition {
      condition     = var.domain_id == null || self.id == var.domain_id
      error_message = "The custom domain must match its existing ID."
    }
  }
}

output "identity" {
  value = {
    service_id     = railway_service.this.id
    domain_id      = railway_custom_domain.this.id
    variable_names = sort(nonsensitive(keys(var.variables)))
  }
}

output "route" {
  value = {
    hostname     = railway_custom_domain.this.domain
    target       = railway_custom_domain.this.dns_record_value
    verification = railway_custom_domain.this.verification_record_value
  }
}
