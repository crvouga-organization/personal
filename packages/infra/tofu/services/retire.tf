# Move only retired instances to unconfigured addresses for deletion.
# Active resources retain their prevent_destroy guards.
moved {
  from = module.platform_service["zoomies"]
  to   = module.retired_platform_service
}
