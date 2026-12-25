# Move only retired instances to unconfigured addresses for deletion.
# Active resources retain their prevent_destroy guards.
moved {
  from = module.broker["nonproduction"]
  to   = module.retired_broker
}

moved {
  from = module.identity["nonproduction"]
  to   = module.retired_identity
}

moved {
  from = module.admin_connector["nonproduction"]
  to   = module.retired_admin_connector
}
