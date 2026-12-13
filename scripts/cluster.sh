#!/usr/bin/env bash
set -euo pipefail

source .lab/config.env
network="$LAB_CLUSTER-metallb"
worker="$LAB_CLUSTER-worker"
if ! docker network inspect "$network" >/dev/null 2>&1; then
  docker network create --driver bridge --internal --subnet "$METALLB_SUBNET" \
    --aux-address "tenant-a=$TENANT_A_IP" --aux-address "tenant-b=$TENANT_B_IP" \
    --label "capsule-lab=$LAB_CLUSTER" "$network"
fi
settings=$(docker network inspect -f '{{.Internal}} {{index .Labels "capsule-lab"}} {{range .IPAM.Config}}{{index .AuxAddress "tenant-a"}} {{index .AuxAddress "tenant-b"}}{{end}}' "$network")
if [[ $settings != "true $LAB_CLUSTER $TENANT_A_IP $TENANT_B_IP" ]]; then
  echo "Configuration inattendue du réseau $network." >&2
  exit 1
fi
clusters=$(kind get clusters)
if grep -Fxq -- "$LAB_CLUSTER" <<< "$clusters"; then
  kind export kubeconfig --name "$LAB_CLUSTER" --kubeconfig "$KUBECONFIG"
else
  kind create cluster --name "$LAB_CLUSTER" --config kind.yaml --kubeconfig "$KUBECONFIG"
fi

for node in "$LAB_CLUSTER-control-plane" "$worker"; do
  docker exec "$node" ip link show dev "$KIND_INTERFACE" >/dev/null || {
    echo "$KIND_INTERFACE introuvable dans $node. Vérifier KIND_INTERFACE dans .lab/config.env." >&2
    exit 1
  }
done

members=$(docker network inspect -f '{{range .Containers}}{{println .Name}}{{end}}' "$network")
if ! grep -Fxq -- "$worker" <<< "$members"; then
  docker network connect --driver-opt "com.docker.network.endpoint.ifname=$METALLB_INTERFACE" "$network" "$worker"
fi

bridge_ip=$(docker inspect -f "{{(index .NetworkSettings.Networks \"$network\").IPAddress}}" "$worker")
if ! docker exec "$worker" ip -4 -o addr show dev "$METALLB_INTERFACE" | grep -Fq " inet $bridge_ip/"; then
  echo "Le bridge $network doit être raccordé à $METALLB_INTERFACE dans $worker. Vérifier .lab/config.env." >&2
  exit 1
fi
