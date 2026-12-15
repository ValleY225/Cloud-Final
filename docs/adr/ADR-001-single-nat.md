# ADR-001: Single NAT Gateway

## Status

Accepted

## Context

Monthly budget cap is **$40**. Dual NAT Gateways (~$32+/mo each with data) would blow the budget before compute and storage.

## Decision

Deploy **one** NAT Gateway in public subnet `10.68.1.0/24` (us-east-1a). Both private app and DB subnets route `0.0.0.0/0` through that NAT.

## Consequences

- Saves roughly one NAT (~$32/mo) vs HA NAT design
- AZ-a NAT failure impacts private egress until replaced (accepted for student budget)
- Cross-AZ data transfer for private instances in us-east-1b is a small extra cost
