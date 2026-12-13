#!/usr/bin/env bash
set -euo pipefail
source .lab/config.env

for tenant in tenant-a tenant-b; do
  ns="$tenant-hello"
  kubectl -n "$ns" wait --for=condition=Programmed gateway/gateway --timeout=2m
  other=tenant-a-hello
  ip=$TENANT_B_IP
  if [[ $tenant == tenant-a ]]; then
    other=tenant-b-hello
    ip=$TENANT_A_IP
  fi
  actor=(kubectl --as="owner-$tenant" --as-group=projectcapsule.dev --as-group=system:authenticated)
  for check in "get pods" "patch gateways.gateway.networking.k8s.io" "patch httproutes.gateway.networking.k8s.io"; do
    read -r verb resource <<< "$check"
    "${actor[@]}" auth can-i "$verb" "$resource" -n "$ns"
    # kubectl exits 1 for an RBAC denial. A connection error must fail the test.
    decision=$("${actor[@]}" auth can-i "$verb" "$resource" -n "$other") || [[ $decision == no ]]
    [[ $decision == no ]]
  done
  for condition in Accepted ResolvedRefs; do
    kubectl -n "$ns" wait httproute/hello --timeout=2m \
      --for="jsonpath={.status.parents[0].conditions[?(@.type==\"$condition\")].status}=True"
  done
  kubectl -n "$ns" wait service/cilium-gateway-gateway --timeout=2m \
    --for="jsonpath={.status.loadBalancer.ingress[0].ip}=$ip"
  kubectl -n "$ns" wait gateway/gateway --timeout=2m \
    --for="jsonpath={.status.addresses[0].value}=$ip"
  url="http://$tenant.localhost/"
  body=$(curl -4fsS --noproxy '*' --connect-timeout 2 --max-time 5 \
    --retry 10 --retry-delay 2 --retry-all-errors --resolve "$tenant.localhost:80:$ip" "$url")
  printf '%s → %s\n' "$url" "$body"
  [[ $body == "Hello from $tenant" ]]
  status=$(curl -4sS --noproxy '*' --max-time 5 -o /dev/null -w '%{http_code}' \
    --resolve "${other%-hello}.localhost:80:$ip" "http://${other%-hello}.localhost/")
  [[ $status == 404 ]]

  # Tester par IP pour qu'une erreur DNS ne masque pas un accès inter-tenant.
  other_ip=$(kubectl -n "$other" get service hello -o jsonpath='{.spec.clusterIP}')
  kubectl -n "$ns" run "isolation-test-$$" --image=curlimages/curl:8.12.1 \
    --restart=Never --attach --rm --pod-running-timeout=2m \
    --overrides='{"spec":{"automountServiceAccountToken":false}}' \
    --command -- sh -ec '
      body=$(curl --noproxy "*" -fsS --max-time 5 http://hello/)
      [ "$body" = "Hello from $1" ]
      rc=0
      curl --noproxy "*" -sS --connect-timeout 3 --max-time 5 "http://$2/" -o /dev/null || rc=$?
      [ "$rc" = 28 ] || { echo "Blocage attendu vers $2, code curl reçu : $rc" >&2; exit 1; }
    ' sh "$tenant" "$other_ip"
done
