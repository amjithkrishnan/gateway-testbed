output "rest_api_id" {
  value = aws_api_gateway_rest_api.this.id
}

output "invoke_url" {
  description = "Base URL inside the VPC (private DNS on the execute-api endpoint). Append /api/..."
  value       = "https://${aws_api_gateway_rest_api.this.id}.execute-api.${var.region}.amazonaws.com/${aws_api_gateway_stage.v1.stage_name}"
}

output "vpc_endpoint_id" {
  value = aws_vpc_endpoint.execute_api.id
}

output "vpc_link_id" {
  value = aws_api_gateway_vpc_link.this.id
}
