#!/usr/bin/env bash
set -euo pipefail

kubectl -n gateway-system wait --for=condition=Programmed gateway/shared --timeout=2m
for tenant in tenant-a tenant-b; do
  ns="$tenant-hello"
  other=tenant-a-hello
  if [[ $tenant == tenant-a ]]; then other=tenant-b-hello; fi
  actor=(kubectl --as="owner-$tenant" --as-group=projectcapsule.dev --as-group=system:authenticated)
  "${actor[@]}" auth can-i get pods -n "$ns"
  # kubectl exits 1 for an RBAC denial. A connection error must fail the test.
  decision=$("${actor[@]}" auth can-i get pods -n "$other") || [[ $decision == no ]]
  [[ $decision == no ]]
  for condition in Accepted ResolvedRefs; do
    kubectl -n "$ns" wait httproute/hello --timeout=2m \
      --for="jsonpath={.status.parents[0].conditions[?(@.type==\"$condition\")].status}=True"
  done
  url="http://$tenant.localhost:$LAB_HTTP_PORT/"
  body=$(curl -4fsS --noproxy '*' --connect-timeout 2 --max-time 5 \
    --retry 10 --retry-delay 2 --retry-all-errors "$url")
  printf '%s → %s\n' "$url" "$body"
  [[ $body == "Hello from $tenant" ]]
done
