output "role" {
  value = var.role
}

output "autoscaling_group_name" {
  value = aws_autoscaling_group.this.name
}

output "host_security_group_id" {
  value = aws_security_group.hosts.id
}
