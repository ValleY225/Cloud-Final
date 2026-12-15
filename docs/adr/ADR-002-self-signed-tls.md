# ADR-002: Self-signed TLS certificate on ALB

## Status

Accepted

## Context

The assignment requires HTTPS on the Application Load Balancer. A public ACM certificate needs a real domain + DNS validation, which this student budget build does not include.

## Decision

Generate a self-signed certificate with Terraform (`tls` provider), import it into ACM, and attach it to the HTTPS listener. HTTP (80) redirects to HTTPS (443).

## Consequences

- Browsers show a certificate warning; demos use `curl -k` or accept the risk dialog
- No dependency on Route53 / paid domain for the course deadline
