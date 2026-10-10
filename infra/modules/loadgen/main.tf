# Load generator (Phase 8): one EC2 instance in the same AZ as everything else, with k6.
# Reached with Session Manager only (no SSH, no inbound rules).
#
# user_data installs a pinned k6 release, tunes the network stack for many short-lived
# connections, and adds `testbed-sync`, which pulls the scripts from the results bucket.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "this" {
  name        = "${var.name_prefix}-loadgen"
  description = "Load generator: no inbound (Session Manager), all outbound"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name_prefix}-loadgen" }
}

resource "aws_instance" "this" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [aws_security_group.this.id]
  iam_instance_profile   = var.instance_profile_name

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    k6_version = var.k6_version
    region     = var.region
    prefix     = var.name_prefix
  })
  user_data_replace_on_change = true

  tags = { Name = "${var.name_prefix}-loadgen" }
}
