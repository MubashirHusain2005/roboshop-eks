resource "aws_sns_topic" "cost_alerts" {
  name = "robotshop-cost-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.cost_alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}


# Allow AWS Budgets and Cost Anomaly Detection to publish to the topic
resource "aws_sns_topic_policy" "cost_alerts" {
  arn = aws_sns_topic.cost_alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCostServices"
      Effect    = "Allow"
      Principal = { Service = ["budgets.amazonaws.com", "costalerts.amazonaws.com"] }
      Action    = "SNS:Publish"
      Resource  = aws_sns_topic.cost_alerts.arn
    }]
  })
}

# ---------- Budget 1: monthly total ----------
resource "aws_budgets_budget" "monthly_total" {
  name         = "robotshop-monthly-total"
  budget_type  = "COST"
  limit_amount = "50"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 50
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost_alerts.arn]
  }

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost_alerts.arn]
  }

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100
    threshold_type            = "PERCENTAGE"
    notification_type         = "FORECASTED"
    subscriber_sns_topic_arns = [aws_sns_topic.cost_alerts.arn]
  }

  depends_on = [aws_sns_topic_policy.cost_alerts]
}

# ---------- Budget 2: compute only ----------
resource "aws_budgets_budget" "compute" {
  name         = "robotshop-compute"
  budget_type  = "COST"
  limit_amount = "30"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name = "Service"
    values = [
      "Amazon Elastic Compute Cloud - Compute",
      "Amazon Elastic Kubernetes Service",
      "Amazon Elastic Load Balancing",
      "EC2 - Other",

    ]
  }

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.cost_alerts.arn]
  }

  depends_on = [aws_sns_topic_policy.cost_alerts]
}

# ---------- Cost Anomaly Detection ----------
# AWS allows only ONE dimensional SERVICE monitor per account. Reuse an
# existing one if provided, otherwise create it.
locals {
  anomaly_monitor_arn = var.existing_anomaly_monitor_arn != "" ? var.existing_anomaly_monitor_arn : aws_ce_anomaly_monitor.services[0].arn
}

resource "aws_ce_anomaly_monitor" "services" {
  count             = var.existing_anomaly_monitor_arn == "" ? 1 : 0
  name              = "robotshop-service-monitor"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

##Subscription alerts through SNS when an anomaly costs $5 or more
#to catch sudden spikes
resource "aws_ce_anomaly_subscription" "alerts" {
  name             = "robotshop-anomaly-alerts"
  frequency        = "IMMEDIATE"
  monitor_arn_list = [local.anomaly_monitor_arn]

  subscriber {
    type    = "SNS"
    address = aws_sns_topic.cost_alerts.arn
  }

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = ["5"]
    }
  }

  depends_on = [aws_sns_topic_policy.cost_alerts]
}