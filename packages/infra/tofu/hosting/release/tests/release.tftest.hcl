mock_provider "railway" {}
mock_provider "graphql" {}

override_data {
  target = data.graphql_query.binding["web"]
  values = {
    query_response = <<-JSON
      {"data":{
        "projectToken":{"id":"11111111-1111-4111-8111-111111111111","projectId":"22222222-2222-4222-8222-222222222222","environmentId":"33333333-3333-4333-8333-333333333333"},
        "serviceInstance":{
          "serviceId":"44444444-4444-4444-8444-444444444444","environmentId":"33333333-3333-4333-8333-333333333333","serviceName":"web",
          "domains":{"customDomains":[{
            "id":"55555555-5555-4555-8555-555555555555","domain":"web.example.test",
            "projectId":"22222222-2222-4222-8222-222222222222","environmentId":"33333333-3333-4333-8333-333333333333",
            "serviceId":"44444444-4444-4444-8444-444444444444","targetPort":8080,"status":{"verified":true}
          }]}
        }
      }}
    JSON
  }
}

override_data {
  target = data.graphql_query.binding["docs"]
  values = {
    query_response = <<-JSON
      {"data":{
        "projectToken":{"id":"11111111-1111-4111-8111-111111111111","projectId":"22222222-2222-4222-8222-222222222222","environmentId":"33333333-3333-4333-8333-333333333333"},
        "serviceInstance":{
          "serviceId":"66666666-6666-4666-8666-666666666666","environmentId":"33333333-3333-4333-8333-333333333333","serviceName":"docs",
          "domains":{"customDomains":[{
            "id":"77777777-7777-4777-8777-777777777777","domain":"docs.example.test",
            "projectId":"22222222-2222-4222-8222-222222222222","environmentId":"33333333-3333-4333-8333-333333333333",
            "serviceId":"66666666-6666-4666-8666-666666666666","targetPort":80,"status":{"verified":true}
          }]}
        }
      }}
    JSON
  }
}

variables {
  image_owner = "example"
  repository  = "org/site.test"
  image_tag   = "0123456789abcdef0123456789abcdef01234567"
  credential  = jsondecode(file("fixture.json"))
}

run "approved_release" {
  command = plan
  assert {
    condition = (
      output.project_id == "22222222-2222-4222-8222-222222222222" &&
      output.services.web.image == "docker.io/example/site.test-web:${var.image_tag}" &&
      output.services.web.health_path == try(local.services.web.health_path, "/") &&
      output.services.web.hostname == try(local.services.web.hostname, null) &&
      data.graphql_query.binding["web"].query_variables.sid == "44444444-4444-4444-8444-444444444444" &&
      data.graphql_query.binding["web"].query_variables.eid == "33333333-3333-4333-8333-333333333333"
    )
    error_message = "The project, scope and rollout outputs must retain their existing values."
  }
  assert {
    condition = length(local.services) == 1 ? true : (
      output.services.docs.image == "docker.io/example/site.test-docs:${var.image_tag}" &&
      data.graphql_query.binding["docs"].query_variables.sid == "66666666-6666-4666-8666-666666666666"
    )
    error_message = "Every service must read its own binding and release its own image."
  }
}

run "wrong_token" {
  command = plan
  variables {
    credential = merge(jsondecode(file("fixture.json")), { token_id = "00000000-0000-4000-8000-000000000000" })
  }
  expect_failures = [output.project_id]
}

run "wrong_manifest_bytes" {
  command = plan
  variables {
    credential = merge(jsondecode(file("fixture.json")), { manifest_sha256 = sha256(trimspace(file("hosting.json"))) })
  }
  expect_failures = [var.credential]
}
