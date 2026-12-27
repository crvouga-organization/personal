# Routine CI releases. The encrypted state's outputs fix the existing services
# and module paths. Never accept creates, moves, imports or deferred reads.
include "scope" {search:"./"};

def existing($expected):
  $expected[.address] as $target |
  (.change.actions == ["no-op"] or ($target.op != "regions" and .change.actions == ["update"])) and
  (.change.before | bound($target.ids));

try (
  .prior_state.values.outputs as $prior |
  $prior.services.value as $services |
  operations($services; .variables) as $expected |
  $prior.project_id.value == .variables.credential.value.project_id and
  scoped($services; $expected) and
  all(.resource_changes[]; existing($expected)) and
  all(.resource_drift[]?; operation($expected[.address]) and existing($expected))
) catch false
