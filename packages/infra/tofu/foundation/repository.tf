locals {
  merge_gate = local.config.github.pr_ready
  pr_rule    = one([for rule in local.merge_gate.ruleset.rules : rule.parameters if rule.type == "pull_request"])
  check_rule = one([for rule in local.merge_gate.ruleset.rules : rule.parameters if rule.type == "required_status_checks"])
  mq_rule    = one([for rule in local.merge_gate.ruleset.rules : rule.parameters if rule.type == "merge_queue"])
  # Freeze adds a required check nothing reports, so no PR can merge.
  # Toggle with .github/workflows/freeze.yml (see packages/infra/README.md).
  required_checks = concat(
    local.check_rule.required_status_checks,
    var.freeze ? [{ context = "frozen", integration_id = 15368 }] : [],
  )
}

# Other repositories manage their own settings. Forget every setting this
# root once adopted for them; nothing is deleted or reset on GitHub.
removed {
  from = github_repository.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_pages.application
  lifecycle { destroy = false }
}
removed {
  from = github_branch_default.application
  lifecycle { destroy = false }
}
removed {
  from = github_actions_repository_permissions.application
  lifecycle { destroy = false }
}
removed {
  from = github_workflow_repository_permissions.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_vulnerability_alerts.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_dependabot_security_updates.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_collaborators.application
  lifecycle { destroy = false }
}
removed {
  from = github_issue_labels.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_environment.application
  lifecycle { destroy = false }
}
removed {
  from = github_repository_ruleset.application_default_branch
  lifecycle { destroy = false }
}
removed {
  from = github_actions_secret.repository
  lifecycle { destroy = false }
}
removed {
  from = github_repository_file.publish
  lifecycle { destroy = false }
}

resource "github_repository" "workspace" {
  name                        = split("/", local.config.github.infra_repo)[1]
  description                 = local.merge_gate.repo_settings.description
  homepage_url                = local.merge_gate.repo_settings.homepage
  visibility                  = local.merge_gate.repo_settings.visibility
  archived                    = local.merge_gate.repo_settings.archived
  topics                      = local.merge_gate.repo_settings.topics
  has_issues                  = local.merge_gate.repo_settings.has_issues
  has_projects                = local.merge_gate.repo_settings.has_projects
  has_wiki                    = local.merge_gate.repo_settings.has_wiki
  has_discussions             = local.merge_gate.repo_settings.has_discussions
  is_template                 = local.merge_gate.repo_settings.is_template
  web_commit_signoff_required = local.merge_gate.repo_settings.web_commit_signoff_required
  allow_forking               = local.merge_gate.repo_settings.allow_forking
  merge_commit_title          = local.merge_gate.repo_settings.merge_commit_title
  merge_commit_message        = local.merge_gate.repo_settings.merge_commit_message
  squash_merge_commit_title   = local.merge_gate.repo_settings.squash_merge_commit_title
  squash_merge_commit_message = local.merge_gate.repo_settings.squash_merge_commit_message
  allow_merge_commit          = local.merge_gate.repo_settings.allow_merge_commit
  allow_squash_merge          = local.merge_gate.repo_settings.allow_squash_merge
  allow_rebase_merge          = local.merge_gate.repo_settings.allow_rebase_merge
  allow_auto_merge            = local.merge_gate.repo_settings.allow_auto_merge
  allow_update_branch         = local.merge_gate.repo_settings.allow_update_branch
  delete_branch_on_merge      = local.merge_gate.repo_settings.delete_branch_on_merge
  security_and_analysis {
    secret_scanning {
      status = local.merge_gate.repo_settings.security_and_analysis.secret_scanning.status
    }
    secret_scanning_push_protection {
      status = local.merge_gate.repo_settings.security_and_analysis.secret_scanning_push_protection.status
    }
  }
  lifecycle { prevent_destroy = true }
}

resource "github_actions_repository_permissions" "workspace" {
  repository           = github_repository.workspace.name
  enabled              = local.merge_gate.actions.enabled
  allowed_actions      = local.merge_gate.actions.allowed_actions
  sha_pinning_required = local.merge_gate.actions.sha_pinning_required
  dynamic "allowed_actions_config" {
    for_each = local.merge_gate.actions.allowed_actions == "selected" ? [local.merge_gate.actions.allowed_actions_config] : []
    content {
      github_owned_allowed = allowed_actions_config.value.github_owned_allowed
      verified_allowed     = allowed_actions_config.value.verified_allowed
      patterns_allowed     = allowed_actions_config.value.patterns_allowed
    }
  }
}

resource "github_workflow_repository_permissions" "workspace" {
  repository                       = github_repository.workspace.name
  default_workflow_permissions     = local.merge_gate.actions.default_workflow_permissions
  can_approve_pull_request_reviews = local.merge_gate.actions.can_approve_pull_request_reviews
}

# GitHub represents disabled vulnerability alerts as a 404, so there is no
# provider resource to import. The first reviewed apply creates the resource by
# enabling alerts; subsequent plans detect drift normally.
resource "github_repository_vulnerability_alerts" "personal" {
  repository = github_repository.workspace.name
  enabled    = local.merge_gate.security.vulnerability_alerts
}

resource "github_repository_dependabot_security_updates" "personal" {
  repository = github_repository.workspace.name
  enabled    = local.merge_gate.security.dependabot_security_updates
  depends_on = [github_repository_vulnerability_alerts.personal]
}

resource "github_repository_collaborators" "workspace" {
  repository = github_repository.workspace.name
  dynamic "user" {
    for_each = { for collaborator in local.merge_gate.collaborators : collaborator.username => collaborator }
    content {
      username   = user.value.username
      permission = user.value.permission
    }
  }
}

resource "github_issue_labels" "personal" {
  repository = github_repository.workspace.name
  dynamic "label" {
    for_each = { for label in concat(local.merge_gate.labels, local.merge_gate.agent_labels) : label.name => label }
    content {
      name        = label.value.name
      color       = label.value.color
      description = label.value.description
    }
  }
}

resource "github_branch_default" "main" {
  repository = github_repository.workspace.name
  branch     = local.merge_gate.repo_settings.default_branch
}
resource "github_repository_ruleset" "main" {
  repository  = github_repository.workspace.name
  name        = local.merge_gate.ruleset.name
  target      = local.merge_gate.ruleset.target
  enforcement = local.merge_gate.ruleset.enforcement
  conditions {
    ref_name {
      include = local.merge_gate.ruleset.conditions.ref_name.include
      exclude = local.merge_gate.ruleset.conditions.ref_name.exclude
    }
  }
  rules {
    deletion                = true
    non_fast_forward        = true
    required_linear_history = contains([for rule in local.merge_gate.ruleset.rules : rule.type], "required_linear_history")
    pull_request {
      allowed_merge_methods             = local.pr_rule.allowed_merge_methods
      dismiss_stale_reviews_on_push     = local.pr_rule.dismiss_stale_reviews_on_push
      require_code_owner_review         = local.pr_rule.require_code_owner_review
      require_last_push_approval        = local.pr_rule.require_last_push_approval
      required_approving_review_count   = local.pr_rule.required_approving_review_count
      required_review_thread_resolution = local.pr_rule.required_review_thread_resolution
    }
    required_status_checks {
      strict_required_status_checks_policy = local.check_rule.strict_required_status_checks_policy
      dynamic "required_check" {
        for_each = local.required_checks
        content {
          context        = required_check.value.context
          integration_id = required_check.value.integration_id
        }
      }
    }
    # GitHub supports merge queues only for organization-owned repositories.
    dynamic "merge_queue" {
      for_each = local.mq_rule == null ? [] : [local.mq_rule]
      content {
        check_response_timeout_minutes    = merge_queue.value.check_response_timeout_minutes
        grouping_strategy                 = merge_queue.value.grouping_strategy
        max_entries_to_build              = merge_queue.value.max_entries_to_build
        max_entries_to_merge              = merge_queue.value.max_entries_to_merge
        merge_method                      = merge_queue.value.merge_method
        min_entries_to_merge              = merge_queue.value.min_entries_to_merge
        min_entries_to_merge_wait_minutes = merge_queue.value.min_entries_to_merge_wait_minutes
      }
    }
  }
}

import {
  to = github_repository.workspace
  id = "personal"
}
import {
  to = github_branch_default.main
  id = "personal"
}
import {
  to = github_repository_ruleset.main
  id = "personal:23686210"
}
import {
  to = github_actions_repository_permissions.workspace
  id = "personal"
}
import {
  to = github_workflow_repository_permissions.workspace
  id = "personal"
}
import {
  to = github_repository_collaborators.workspace
  id = "personal"
}
import {
  to = github_issue_labels.personal
  id = "personal"
}
import {
  to = github_repository_dependabot_security_updates.personal
  id = "personal"
}

import {
  to = github_repository_vulnerability_alerts.personal
  id = "personal"
}
