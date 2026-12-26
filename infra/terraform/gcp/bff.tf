# ---------------------------------------------------------------------------
# Integration BFF Cloud Run service, maintenance job, Artifact Registry,
# Secret Manager containers, and Cloud Scheduler trigger.
# Strictly gated on Blaze pay-as-you-go projects (local.is_blaze && local.paid_level)
# so Spark environments stay 100% untouched.
# ---------------------------------------------------------------------------

locals {
  bff_enabled = local.is_blaze && local.paid_level
  bff_deploy  = local.bff_enabled && var.integration_bff_image != ""
  bff_env     = var.github_environment == "production" ? "production" : "test"

  bff_apis = local.bff_enabled ? [
    "run.googleapis.com",
    "artifactregistry.googleapis.com",
    "secretmanager.googleapis.com",
    "cloudscheduler.googleapis.com",
  ] : []

  bff_allowed_origins = join(",", distinct(concat(
    [for d in local.live_domains : "https://${d}"],
    var.integration_bff_allowed_origins,
  )))

  bff_max_instances = (
    var.integration_bff_max_instances > 0
    ? var.integration_bff_max_instances
    : (local.bff_env == "production" ? 5 : 2)
  )
}

resource "google_project_service" "bff_apis" {
  provider           = google-beta
  for_each           = toset(local.bff_apis)
  service            = each.key
  disable_on_destroy = false
}

# ---------------------------------------------------------------------------
# Artifact Registry repository with strict image retention / cost cap.
# ---------------------------------------------------------------------------

resource "google_artifact_registry_repository" "integration_bff" {
  provider      = google-beta
  count         = local.bff_enabled ? 1 : 0
  location      = var.region
  repository_id = "integration-bff"
  description   = "Container images for FoodSavr Integration BFF and maintenance job."
  format        = "DOCKER"

  cleanup_policy_dry_run = false

  cleanup_policies {
    id     = "delete-untagged"
    action = "DELETE"
    condition {
      tag_state  = "UNTAGGED"
      older_than = "86400s"
    }
  }

  cleanup_policies {
    id     = "keep-recent-tagged"
    action = "KEEP"
    most_recent_versions {
      keep_count = 3
    }
  }

  depends_on = [google_project_service.bff_apis]
}

# ---------------------------------------------------------------------------
# Least-privilege runtime service account & Secret Manager containers.
# Secret values are NEVER stored in Terraform state or git; operators populate
# them out-of-band via gcloud / Secret Manager console.
# ---------------------------------------------------------------------------

resource "google_service_account" "integration_bff_run" {
  provider     = google-beta
  count        = local.bff_enabled ? 1 : 0
  account_id   = "integration-bff-run"
  display_name = "Integration BFF Cloud Run runtime (least-privilege)"

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_project_iam_member" "integration_bff_firestore" {
  provider = google-beta
  count    = local.bff_enabled ? 1 : 0
  project  = var.project_id
  role     = "roles/datastore.user"
  member   = "serviceAccount:${google_service_account.integration_bff_run[0].email}"
}

resource "google_secret_manager_secret" "integration_bff_providers" {
  provider  = google-beta
  count     = local.bff_enabled ? 1 : 0
  secret_id = "integration-bff-providers"

  replication {
    auto {}
  }

  depends_on = [google_project_service.bff_apis]
}

resource "google_secret_manager_secret" "integration_bff_token_key" {
  provider  = google-beta
  count     = local.bff_enabled ? 1 : 0
  secret_id = "integration-bff-token-key"

  replication {
    auto {}
  }

  depends_on = [google_project_service.bff_apis]
}

resource "google_secret_manager_secret_iam_member" "integration_bff_providers_access" {
  provider  = google-beta
  count     = local.bff_enabled ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.integration_bff_providers[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.integration_bff_run[0].email}"
}

resource "google_secret_manager_secret_iam_member" "integration_bff_token_key_access" {
  provider  = google-beta
  count     = local.bff_enabled ? 1 : 0
  project   = var.project_id
  secret_id = google_secret_manager_secret.integration_bff_token_key[0].secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.integration_bff_run[0].email}"
}

# ---------------------------------------------------------------------------
# Cloud Run v2 Integration BFF Service (scale-to-zero + strict resource caps).
# ---------------------------------------------------------------------------

resource "google_cloud_run_v2_service" "integration_bff" {
  provider            = google-beta
  count               = local.bff_deploy ? 1 : 0
  name                = "integration-bff"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_policy     = "DELETE"
  deletion_protection = false

  template {
    service_account                  = google_service_account.integration_bff_run[0].email
    max_instance_request_concurrency = 20
    timeout                          = "30s"

    scaling {
      min_instance_count = 0
      max_instance_count = local.bff_max_instances
    }

    containers {
      image = var.integration_bff_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "256Mi"
        }
        cpu_idle          = true
        startup_cpu_boost = false
      }

      env {
        name  = "APP_ENV"
        value = local.bff_env
      }
      env {
        name  = "GCP_PROJECT_ID"
        value = var.project_id
      }
      env {
        name  = "GCP_PROJECT_NUMBER"
        value = tostring(local.project_number)
      }
      env {
        name  = "ALLOWED_ORIGINS"
        value = local.bff_allowed_origins
      }
      env {
        name  = "APP_CHECK_ENFORCE"
        value = local.bff_env == "production" ? "true" : tostring(var.integration_bff_app_check_enforce)
      }
      env {
        name  = "ALLOW_MOCK_PROVIDERS"
        value = local.bff_env == "production" ? "false" : tostring(var.integration_bff_allow_mock_providers)
      }
      env {
        name  = "INTEGRATION_PROVIDERS_SECRET"
        value = "${google_secret_manager_secret.integration_bff_providers[0].id}/versions/latest"
      }
      env {
        name = "TOKEN_ENCRYPTION_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.integration_bff_token_key[0].secret_id
            version = "latest"
          }
        }
      }

      startup_probe {
        http_get {
          path = "/health"
        }
        initial_delay_seconds = 1
        period_seconds        = 5
        failure_threshold     = 3
      }

      liveness_probe {
        http_get {
          path = "/health"
        }
        period_seconds = 30
      }
    }
  }

  depends_on = [
    google_project_service.bff_apis,
    google_project_iam_member.integration_bff_firestore,
    google_secret_manager_secret_iam_member.integration_bff_providers_access,
    google_secret_manager_secret_iam_member.integration_bff_token_key_access,
  ]
}

# Public Cloud Run invoker; authentication, App Check, entitlement, and rate
# limiting are enforced in the Go BFF application layer.
resource "google_cloud_run_v2_service_iam_member" "integration_bff_public_invoker" {
  provider = google-beta
  count    = local.bff_deploy ? 1 : 0
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.integration_bff[0].name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# ---------------------------------------------------------------------------
# Cloud Run v2 Maintenance Job & Cloud Scheduler daily trigger.
# ---------------------------------------------------------------------------

resource "google_cloud_run_v2_job" "integration_bff_maintenance" {
  provider            = google-beta
  count               = local.bff_deploy ? 1 : 0
  name                = "integration-bff-maintenance"
  location            = var.region
  deletion_policy     = "DELETE"
  deletion_protection = false

  template {
    task_count = 1
    template {
      service_account = google_service_account.integration_bff_run[0].email
      max_retries     = 0
      timeout         = "300s"

      containers {
        image   = var.integration_bff_image
        command = ["/maintenance"]

        resources {
          limits = {
            cpu    = "1"
            memory = "512Mi"
          }
        }

        env {
          name  = "APP_ENV"
          value = local.bff_env
        }
        env {
          name  = "GCP_PROJECT_ID"
          value = var.project_id
        }
      }
    }
  }

  depends_on = [
    google_project_service.bff_apis,
    google_project_iam_member.integration_bff_firestore,
  ]
}

resource "google_service_account" "integration_bff_scheduler" {
  provider     = google-beta
  count        = local.bff_deploy ? 1 : 0
  account_id   = "integration-bff-scheduler"
  display_name = "Cloud Scheduler invoker for Integration BFF maintenance job"

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_cloud_run_v2_job_iam_member" "integration_bff_scheduler_invoker" {
  provider = google-beta
  count    = local.bff_deploy ? 1 : 0
  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_job.integration_bff_maintenance[0].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.integration_bff_scheduler[0].email}"
}

resource "google_cloud_scheduler_job" "integration_bff_maintenance_daily" {
  provider         = google-beta
  count            = local.bff_deploy ? 1 : 0
  name             = "integration-bff-maintenance-daily"
  region           = var.scheduler_region
  description      = "Daily bounded Firestore cleanup of expired Integration BFF cache and rate-limit records."
  schedule         = var.integration_bff_maintenance_schedule
  time_zone        = "Etc/UTC"
  attempt_deadline = "320s"

  http_target {
    http_method = "POST"
    uri         = "https://${var.region}-run.googleapis.com/apis/run.googleapis.com/v1/namespaces/${var.project_id}/jobs/${google_cloud_run_v2_job.integration_bff_maintenance[0].name}:run"

    oauth_token {
      service_account_email = google_service_account.integration_bff_scheduler[0].email
    }
  }

  depends_on = [
    google_project_service.bff_apis,
    google_cloud_run_v2_job_iam_member.integration_bff_scheduler_invoker,
  ]
}
