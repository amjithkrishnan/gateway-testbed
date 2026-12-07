# Gateway test-bed

A controlled, repeatable comparison of AWS API Gateway, Spring Cloud Gateway and Kong Gateway OSS on security and performance, running on AWS. All three gateways sit in front of the same backend with equivalent login and rate-limit rules, and a direct route with no gateway is kept as the baseline.

The code was written for the MSc research project "Security and Performance Comparison of Cloud API Gateways" (National College of Ireland, 2026). `IMPLEMENTATION_STEPS.md` explains how the set-up fits together and in what order it can be rebuilt; the exact commands are in the Configuration Manual submitted with the report.

Main folders: `backend/` (shared Spring Boot service), `gateways/` (Spring Cloud Gateway code and Kong notes), `infra/` (Terraform), `load-tests/` (k6 scenarios and run scripts), `scripts/` (tokens, Kong key and security checks) and `analysis/` (results, statistics and figures).
