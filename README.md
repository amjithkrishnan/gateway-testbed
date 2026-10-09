# Gateway test-bed

A controlled comparison of AWS API Gateway, Spring Cloud Gateway and Kong Gateway OSS
on security and performance, running on AWS.

- `backend/`: the shared backend service (Spring Boot, Java 21), its `openapi.yaml` and its Dockerfile.
- `IMPLEMENTATION_STEPS.md`: phase-by-phase build guide for the whole test-bed.

Start with Phase 0 and Phase 1 in `IMPLEMENTATION_STEPS.md`.
