#!/usr/bin/env bash
set -euo pipefail

kind delete cluster --name "$LAB_CLUSTER" --kubeconfig "$KUBECONFIG"
network="$LAB_CLUSTER-metallb"
if [[ $(docker network ls --filter "label=capsule-lab=$LAB_CLUSTER" --format '{{.Name}}') == "$network" ]]; then
  docker network rm "$network"
fi
