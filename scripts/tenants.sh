#!/usr/bin/env bash
set -euo pipefail

kubectl apply -f manifests/tenant-isolation.yaml

for tenant in tenant-a tenant-b; do
  dir="manifests/$tenant"
  kubectl apply -f "$dir/tenant.yaml"
  kubectl wait --for=condition=Ready "tenant/$tenant" --timeout=2m

  namespace=$(kubectl get -f "$dir/namespace.yaml" --ignore-not-found -o name)
  if [[ -z $namespace ]]; then
    kubectl --as="owner-$tenant" --as-group=projectcapsule.dev --as-group=system:authenticated \
      create -f "$dir/namespace.yaml"
  fi
  kubectl wait --for="jsonpath={.metadata.labels.capsule\.clastix\.io/tenant}=$tenant" \
    -f "$dir/namespace.yaml" --timeout=90s

  kubectl -n "$tenant-hello" wait --for=create ciliumnetworkpolicy/namespace-isolation --timeout=2m
  kubectl apply -k "$dir"
  kubectl -n "$tenant-hello" rollout status deployment/hello --timeout=3m
done
