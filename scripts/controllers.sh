#!/usr/bin/env bash
set -euo pipefail
source .lab/config.env
export KIND_INTERFACE METALLB_INTERFACE

kubectl apply --server-side -k manifests/gateway-api
kubectl wait --for=condition=Established --timeout=90s crd/gateways.gateway.networking.k8s.io

# Avant le démarrage de Cilium, l’API est joignable via l’adresse du nœud.
api_ip=$(kubectl get node "$LAB_CLUSTER-control-plane" \
  -o 'jsonpath={.status.addresses[?(@.type=="InternalIP")].address}')
LAB_API_IP="$api_ip" helmfile sync

kubectl wait --for=condition=Ready nodes --all --timeout=3m
kubectl rollout status -n kube-system deployment/coredns --timeout=3m

sed -e "s/@TENANT_A_IP@/$TENANT_A_IP/g" -e "s/@TENANT_B_IP@/$TENANT_B_IP/g" \
  -e "s/@METALLB_INTERFACE@/$METALLB_INTERFACE/g" manifests/metallb.yaml.in | kubectl apply -f -
