#!/usr/bin/env bash
set -euo pipefail

if ! [[ $LAB_HTTP_PORT =~ ^[1-9][0-9]{0,4}$ ]] || (( LAB_HTTP_PORT > 65535 )); then
  echo "LAB_HTTP_PORT doit être un numéro de port entre 1 et 65535." >&2
  exit 1
fi

clusters=$(kind get clusters)
if ! grep -Fxq "$LAB_CLUSTER" <<< "$clusters"; then
  sed -E "s/^( +hostPort:) [0-9]+$/\\1 $LAB_HTTP_PORT/" kind.yaml |
    kind create cluster --name "$LAB_CLUSTER" --config - --kubeconfig "$KUBECONFIG" \
    --image kindest/node:v1.36.1@sha256:3489c7674813ba5d8b1a9977baea8a6e553784dab7b84759d1014dbd78f7ebd5
else
  published=$(docker port "$LAB_CLUSTER-worker" 8080/tcp)
  if [[ $published != "127.0.0.1:$LAB_HTTP_PORT" ]]; then
    echo "Le worker de $LAB_CLUSTER publie $published. Vérifier LAB_HTTP_PORT ou choisir un autre LAB_CLUSTER." >&2
    exit 1
  fi
  kind export kubeconfig --name "$LAB_CLUSTER" --kubeconfig "$KUBECONFIG"
fi

kubectl apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml
kubectl wait --for=condition=Established --timeout=90s crd/gateways.gateway.networking.k8s.io

# Cilium needs the API server's node address until Kubernetes Services work.
api_ip=$(kubectl get node "$LAB_CLUSTER-control-plane" -o 'jsonpath={.status.addresses[?(@.type=="InternalIP")].address}')
helm upgrade --install cilium cilium --repo https://helm.cilium.io --version 1.20.5 \
  -n kube-system -f manifests/cilium-values.yaml --set-string "k8sServiceHost=$api_ip" --wait --timeout 10m
kubectl wait --for=condition=Ready nodes --all --timeout=3m
kubectl rollout status -n kube-system deployment/coredns --timeout=3m

helm upgrade --install capsule oci://ghcr.io/projectcapsule/charts/capsule --version 0.15.2 \
  -n capsule-system --create-namespace --set certManager.generateCertificates=false \
  --set tls.enableController=true --set tls.create=true --wait --timeout 10m
kubectl apply -f manifests/gateway.yaml

for tenant in tenant-a tenant-b; do
  owner="owner-$tenant"
  ns="$tenant-hello"
  sed -e "s/TENANT/$tenant/g" -e "s/OWNER/$owner/g" manifests/tenant.yaml.in | kubectl apply -f -
  kubectl wait --for=condition=Ready "tenant/$tenant" --timeout=2m
  actor=(kubectl --as="$owner" --as-group=projectcapsule.dev --as-group=system:authenticated)
  existing_namespace=$(kubectl get ns "$ns" --ignore-not-found -o name)
  if [[ -z $existing_namespace ]]; then
    "${actor[@]}" create namespace "$ns"
  fi
  kubectl wait --for="jsonpath={.metadata.labels.capsule\\.clastix\\.io/tenant}=$tenant" "namespace/$ns" --timeout=90s
  sed "s/TENANT/$tenant/g" manifests/hello.yaml.in | kubectl -n "$ns" apply -f -
  kubectl -n "$ns" rollout status deployment/hello --timeout=3m
done
