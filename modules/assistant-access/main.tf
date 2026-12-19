# The API pod's own AWS role, for the front desk assistant (app ADR 0017).
#
# Only the clinicflow-api service account in one namespace can assume it, through a
# projected token with the sts.amazonaws.com audience. It may call one model, through
# one cross-region inference profile, and nothing else. The node's instance role is
# not involved: pods still cannot reach instance metadata (ADR 0009).

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id            = data.aws_caller_identity.current.account_id
  region                = data.aws_region.current.region
  inference_profile_arn = "arn:aws:bedrock:${local.region}:${local.account_id}:inference-profile/${var.inference_profile_id}"
  foundation_model_arns = [
    for r in var.model_regions : "arn:aws:bedrock:${r}::foundation-model/${var.model_id}"
  ]
}

data "aws_iam_policy_document" "trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${var.issuer_host}:sub"
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${var.issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "api" {
  name                 = "${var.name}-api"
  description          = "Front desk assistant: the clinicflow-api pod calls one Bedrock model"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "invoke" {
  # Converse and ConverseStream are authorised by the InvokeModel actions.
  statement {
    sid       = "InvokeThroughTheInferenceProfile"
    effect    = "Allow"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [local.inference_profile_arn]
  }

  # The profile routes each call to the model in one of these Regions. The condition
  # allows that hop only when it comes through this profile, so the model cannot be
  # called directly or through another profile.
  statement {
    sid       = "InvokeTheModelOnlyViaTheProfile"
    effect    = "Allow"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = local.foundation_model_arns

    condition {
      test     = "StringEquals"
      variable = "bedrock:InferenceProfileArn"
      values   = [local.inference_profile_arn]
    }
  }
}

resource "aws_iam_role_policy" "invoke" {
  name   = "invoke-assistant-model"
  role   = aws_iam_role.api.id
  policy = data.aws_iam_policy_document.invoke.json
}

# Cost guard. Anthropic models are billed through AWS Marketplace, so a budget filtered
# on the Amazon Bedrock service would not see them. The account-wide budget still does;
# this alarm reacts within the hour instead of waiting for billing data.
resource "aws_cloudwatch_metric_alarm" "output_tokens" {
  alarm_name          = "${var.name}-assistant-output-tokens"
  alarm_description   = "The assistant produced more than ${var.hourly_output_token_alarm} output tokens in an hour"
  namespace           = "AWS/Bedrock"
  metric_name         = "OutputTokenCount"
  dimensions          = { ModelId = var.inference_profile_id }
  statistic           = "Sum"
  period              = 3600
  evaluation_periods  = 1
  threshold           = var.hourly_output_token_alarm
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching" # no calls, no data
  alarm_actions       = var.alarm_topic_arn == "" ? [] : [var.alarm_topic_arn]
}
