terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0, < 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5, < 4.0"
    }
  }

  # Local state is fine for a single-person project. Keep terraform.tfstate out of Git
  # (it is in .gitignore) and back it up; it is how Terraform knows what to destroy.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project = "gateway-testbed"
      Owner   = "amjith"
      Purpose = "MSc research - NCI"
    }
  }
}
