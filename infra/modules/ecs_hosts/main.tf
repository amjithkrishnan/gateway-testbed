# A fixed-size group of EC2 hosts registered to the ECS cluster with a "role" attribute.
#
# Reused for every workload: role = "backend" now, "kong" and "scg" later. ECS services
# use a placement constraint (attribute:role == <role>) so each workload runs only on its
# own hosts. Same instance type for Kong and Spring Cloud Gateway = requirement R5.

data "aws_ssm_parameter" "ecs_ami" {
  # Latest ECS-optimised Amazon Linux 2023 AMI (x86_64)
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/recommended/image_id"
}

resource "aws_security_group" "hosts" {
  name        = "${var.name_prefix}-${var.role}-hosts"
  description = "ECS hosts for ${var.role}: no inbound, all outbound (tasks use their own ENIs and SGs)"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-${var.role}-hosts" }
}

resource "aws_launch_template" "this" {
  name_prefix   = "${var.name_prefix}-${var.role}-"
  image_id      = data.aws_ssm_parameter.ecs_ami.value
  instance_type = var.instance_type

  iam_instance_profile {
    name = var.instance_profile_name
  }

  vpc_security_group_ids = [aws_security_group.hosts.id]

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 2
  }

  monitoring {
    enabled = true # 1-minute EC2 metrics
  }

  user_data = base64encode(<<-EOT
    #!/bin/bash
    cat >> /etc/ecs/ecs.config <<'CFG'
    ECS_CLUSTER=${var.cluster_name}
    ECS_INSTANCE_ATTRIBUTES={"role":"${var.role}"}
    ECS_ENABLE_CONTAINER_METADATA=true
    CFG
  EOT
  )

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.name_prefix}-${var.role}-host"
      Role = var.role
    }
  }
}

resource "aws_autoscaling_group" "this" {
  name                = "${var.name_prefix}-${var.role}-hosts"
  min_size            = var.host_count
  max_size            = var.host_count
  desired_capacity    = var.host_count
  vpc_zone_identifier = [var.subnet_id]
  health_check_type   = "EC2"

  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }

  tag {
    key                 = "Name"
    value               = "${var.name_prefix}-${var.role}-host"
    propagate_at_launch = true
  }
}
