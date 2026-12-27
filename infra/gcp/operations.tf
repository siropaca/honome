terraform {
  backend "gcs" {}
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

variable "project" { type = string }
variable "project_number" { type = string }
variable "billing_account" { type = string }
variable "notification_channels" {
  type = object({
    email  = string
    mobile = string
  })
}
variable "health_host" { type = string }
variable "archive_bucket" { type = string }
variable "job_image" { type = string }
variable "backup_database_secret" { type = string }
variable "cloudflare_account_secret" { type = string }
variable "cloudflare_observability_secret" { type = string }
variable "restore_secrets" {
  type    = map(string)
  default = {}
}
variable "archive_retention_locked" {
  type    = bool
  default = false
}
variable "backup_first_copy" {
  type    = bool
  default = false
}
variable "backup_first_week" {
  type    = bool
  default = false
}
variable "schedules_paused" {
  type    = bool
  default = true
}

provider "google" { project = var.project }

locals {
  region   = "asia-northeast1"
  channels = [var.notification_channels.email, var.notification_channels.mobile]
  jobs = {
    backup-write = {
      account = "writer"
      args = ["apps/server/scripts/db-backup.ts", "write"]
      environment = { BACKUP_BUCKET = var.archive_bucket }
      secrets = { BACKUP_DATABASE_URL = var.backup_database_secret }
      timeout = "1500s"
    }
    backup-check = {
      account = "reader"
      args = ["apps/server/scripts/db-backup.ts", "check"]
      environment = {
        BACKUP_BUCKET     = var.archive_bucket
        BACKUP_FIRST_COPY = var.backup_first_copy ? "yes" : "no"
      }
      secrets = {}
      timeout = "60s"
    }
    backup-weekly = {
      account = "reader"
      args = ["apps/server/scripts/verify-backup.ts"]
      environment = {
        BACKUP_BUCKET     = var.archive_bucket
        BACKUP_FIRST_WEEK = var.backup_first_week ? "yes" : "no"
      }
      secrets = {}
      timeout = "3600s"
    }
    watch = {
      account = "watch"
      args = ["apps/server/scripts/check-alerts.ts"]
      environment = {
        MONITOR_PROJECT       = var.project
        MONITOR_API_WORKER    = "honome-api"
        MONITOR_ERASER_WORKER = "honome-photo-eraser"
      }
      secrets = {
        CLOUDFLARE_ACCOUNT_ID          = var.cloudflare_account_secret
        CLOUDFLARE_OBSERVABILITY_TOKEN = var.cloudflare_observability_secret
      }
      timeout = "120s"
    }
    db-restore = {
      account = "restorer"
      args = ["apps/server/scripts/db-restore.ts"]
      environment = { BACKUP_BUCKET = var.archive_bucket }
      secrets = var.restore_secrets
      timeout = "3600s"
    }
    verify-restore = {
      account = "restorer"
      args = ["apps/server/scripts/verify-restore.ts"]
      environment = {}
      secrets = { for key, secret in var.restore_secrets : key => secret if contains(["RESTORE_DATABASE_URL", "RESTORE_PRODUCTION_URL"], key) }
      timeout = "600s"
    }
  }
  secrets = merge([
    for job in values(local.jobs) : {
      for secret in values(job.secrets) : "${job.account}/${secret}" => {
        account = job.account
        secret  = secret
      }
    }
  ]...)
  schedules = {
    backup-write  = "30 4 * * *"
    backup-check  = "0 5 * * *"
    backup-weekly = "15 5 * * 1"
    watch         = "7 * * * *"
  }
  daily_alerts = toset([
    "dueWithin12h", "overdue", "missingObjects", "corruptObjects",
    "photo_erasure_absent", "daily_cleanup_absent", "usage_expiry_absent",
    "backup_daily_absent", "backup_weekly_absent", "watch_failed",
  ])
  archive_roles = {
    writer   = "roles/storage.objectCreator"
    reader   = "roles/storage.objectViewer"
    restorer = "roles/storage.objectViewer"
  }
}

resource "google_service_account" "operations" {
  for_each   = toset(["writer", "reader", "watch", "restorer", "scheduler"])
  account_id = "honome-ops-${each.value}"
}

resource "google_storage_bucket" "archive" {
  name                        = var.archive_bucket
  location                    = upper(local.region)
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  soft_delete_policy { retention_duration_seconds = 0 }
  retention_policy {
    is_locked       = var.archive_retention_locked
    retention_period = 2592000
  }
  lifecycle_rule {
    condition { age = 31 }
    action { type = "Delete" }
  }
}

resource "google_storage_bucket_iam_member" "archive" {
  for_each = local.archive_roles
  bucket   = google_storage_bucket.archive.name
  role     = each.value
  member   = google_service_account.operations[each.key].member
}

resource "google_secret_manager_secret_iam_member" "job" {
  for_each  = local.secrets
  secret_id = each.value.secret
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.operations[each.value.account].member
}

resource "google_project_iam_member" "watch_logs" {
  project = var.project
  role    = "roles/logging.viewer"
  member  = google_service_account.operations["watch"].member
}

resource "google_cloud_run_v2_job" "operations" {
  for_each            = local.jobs
  name                = each.key
  location            = local.region
  deletion_protection = true
  template {
    template {
      service_account = google_service_account.operations[each.value.account].email
      timeout         = each.value.timeout
      max_retries     = 0
      containers {
        image   = var.job_image
        command = ["node"]
        args    = each.value.args
        resources {
          limits = { cpu = "1", memory = each.key == "watch" ? "512Mi" : "2Gi" }
        }
        dynamic "env" {
          for_each = each.value.environment
          content {
            name  = env.key
            value = env.value
          }
        }
        dynamic "env" {
          for_each = each.value.secrets
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value
                version = "latest"
              }
            }
          }
        }
      }
    }
  }
  depends_on = [google_secret_manager_secret_iam_member.job, google_storage_bucket_iam_member.archive]
}

resource "google_cloud_run_v2_job_iam_member" "scheduler" {
  for_each = local.schedules
  name     = google_cloud_run_v2_job.operations[each.key].name
  location = local.region
  role     = "roles/run.invoker"
  member   = google_service_account.operations["scheduler"].member
}

resource "google_cloud_scheduler_job" "operations" {
  for_each  = local.schedules
  name      = each.key
  region    = local.region
  schedule  = each.value
  time_zone = "Asia/Tokyo"
  paused    = var.schedules_paused
  http_target {
    http_method = "POST"
    uri         = "https://run.googleapis.com/v2/projects/${var.project}/locations/${local.region}/jobs/${google_cloud_run_v2_job.operations[each.key].name}:run"
    oauth_token {
      service_account_email = google_service_account.operations["scheduler"].email
      scope                 = "https://www.googleapis.com/auth/cloud-platform"
    }
  }
  depends_on = [google_cloud_run_v2_job_iam_member.scheduler]
}

resource "google_monitoring_uptime_check_config" "api" {
  display_name     = "HONOME API"
  timeout          = "2s"
  period           = "300s"
  selected_regions = ["ASIA_PACIFIC", "USA", "EUROPE"]
  monitored_resource {
    type   = "uptime_url"
    labels = { project_id = var.project, host = var.health_host }
  }
  http_check {
    path         = "/v1/health"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }
}

resource "google_monitoring_alert_policy" "uptime" {
  display_name          = "HONOME API が停止または遅延"
  combiner              = "OR"
  notification_channels = local.channels
  conditions {
    display_name = "5分の確認が2回連続で失敗"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.api.uptime_check_id}\""
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      duration        = "600s"
      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_FRACTION_TRUE"
      }
      trigger { count = 1 }
    }
  }
}

resource "google_monitoring_alert_policy" "operations_daily" {
  for_each              = local.daily_alerts
  display_name          = "HONOME の運用の知らせ (${each.key})"
  combiner              = "OR"
  notification_channels = local.channels
  alert_strategy {
    notification_rate_limit { period = "86400s" }
    auto_close = "90000s"
  }
  conditions {
    display_name = each.key
    condition_matched_log {
      filter = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"watch\" AND jsonPayload.event=\"watch_alert\" AND jsonPayload.signal=\"${each.key}\""
    }
  }
}

resource "google_monitoring_alert_policy" "operations" {
  display_name          = "HONOME の運用の知らせ"
  combiner              = "OR"
  notification_channels = local.channels
  alert_strategy {
    notification_rate_limit { period = "300s" }
    auto_close = "1800s"
  }
  conditions {
    display_name = "集計または週次の確かめで異常"
    condition_matched_log {
      filter = "resource.type=\"cloud_run_job\" AND ((resource.labels.job_name=\"watch\" AND jsonPayload.event=\"watch_alert\" AND jsonPayload.signal=\"record_rejection\") OR (resource.labels.job_name=\"backup-weekly\" AND jsonPayload.event=\"backup_weekly\" AND jsonPayload.failed=1))"
      label_extractors = {
        signal = "EXTRACT(jsonPayload.signal)"
        code   = "EXTRACT(jsonPayload.code)"
      }
    }
  }
}

resource "google_logging_metric" "watch_completed" {
  name   = "honome/watch_completed"
  filter = "resource.type=\"cloud_run_job\" AND resource.labels.job_name=\"watch\" AND jsonPayload.event=\"watch_completed\" AND jsonPayload.completed=1"
  metric_descriptor {
    metric_kind = "DELTA"
    value_type  = "INT64"
  }
}

resource "google_monitoring_alert_policy" "watch_absent" {
  display_name          = "HONOME の集計が2時間30分届かない"
  combiner              = "OR"
  notification_channels = local.channels
  conditions {
    display_name = "集計の正常終了なし"
    condition_absent {
      filter   = "metric.type=\"logging.googleapis.com/user/${google_logging_metric.watch_completed.name}\" AND resource.type=\"cloud_run_job\""
      duration = "9000s"
      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_SUM"
      }
    }
  }
}

resource "google_billing_budget" "operations" {
  billing_account = var.billing_account
  display_name    = "HONOME"
  budget_filter { projects = ["projects/${var.project_number}"] }
  amount {
    specified_amount {
      currency_code = "JPY"
      units         = "1000"
    }
  }
  threshold_rules { threshold_percent = 1.0 }
  all_updates_rule {
    monitoring_notification_channels = [var.notification_channels.email]
    disable_default_iam_recipients   = true
  }
}
