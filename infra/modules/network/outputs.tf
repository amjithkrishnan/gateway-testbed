output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

output "primary_az" {
  description = "The single Availability Zone every test component runs in."
  value       = local.primary_az
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  value = aws_subnet.private[*].id
}

output "primary_private_subnet_id" {
  description = "Private subnet in the primary AZ: use for all ECS hosts, tasks, NLB and the load generator."
  value       = aws_subnet.private[0].id
}

output "primary_public_subnet_id" {
  value = aws_subnet.public[0].id
}
