terraform {
  required_providers {
    railway = { source = "terraform-community-providers/railway", version = "= 0.6.2" }
  }
}

variable "project_id" { type = string }
variable "environment_id" { type = string }
variable "name" { type = string }
variable "service_id" { type = string }
variable "image" { type = string }
variable "variables" {
  type      = map(string)
  sensitive = true
}

resource "railway_service" "this" {
  name         = var.name
  project_id   = var.project_id
  source_image = var.image
  regions      = [{ region = "us-west2", num_replicas = 1 }]
  lifecycle {
    # The release state owns image and region updates. Railway can return
    # null for existing volumes, which would otherwise force replacement.
    ignore_changes  = [source_image, volume, regions]
    prevent_destroy = true
    postcondition {
      condition     = var.service_id == null || self.id == var.service_id
      error_message = "The service must match its existing ID."
    }
  }
}

resource "railway_variable_collection" "this" {
  service_id     = railway_service.this.id
  environment_id = var.environment_id
  variables      = [for name, value in var.variables : { name = name, value = value }]
  lifecycle { prevent_destroy = true }
}

output "id" { value = railway_service.this.id }
