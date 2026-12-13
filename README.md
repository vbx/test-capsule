# Tester Capsule sur Kind avec Cilium Gateway API

Chaque tenant possède une Gateway dans son namespace et une IP MetalLB dédiée sur le port HTTP 80. Cilium lit le nom d’hôte et dirige chaque requête vers le service `hello` du tenant correspondant. Capsule rattache les namespaces aux tenants et gère les droits de leurs propriétaires.

| Tenant Capsule | Propriétaire | Namespace | Nom HTTP et IP locale |
| --- | --- | --- | --- |
| `tenant-a` | `owner-tenant-a` | `tenant-a-hello` | `tenant-a.localhost` → `TENANT_A_IP` |
| `tenant-b` | `owner-tenant-b` | `tenant-b-hello` | `tenant-b.localhost` → `TENANT_B_IP` |

## Outils à installer sur la machine hôte

Le lab a été testé sur **Linux x86-64 avec cgroup v2**. Avant de commencer, vérifier que les outils suivants sont disponibles sur la machine.

| Outil | Utilisation |
| --- | --- |
| Git | Cloner le dépôt. |
| Python 3 et iproute2 | Détecter les réseaux IPv4 disponibles avant de créer le cluster. |
| Bash, sed et grep | Exécuter les tâches de préparation de Kind et les tests. Ces outils sont généralement fournis par la distribution. |
| Docker Engine récent avec prise en charge de `com.docker.network.endpoint.ifname` et sa CLI `docker` | Lancer les deux nœuds Kind. Utiliser un moteur local démarré en mode rootful, accessible au compte qui lance le lab. Cilium a besoin de conteneurs privilégiés pour charger ses programmes eBPF. |
| mise | Fournir les versions des outils Kubernetes prévues par le projet. [Guide de mise](https://mise.jdx.dev/getting-started.html) |
| curl | Tester les deux routes HTTP depuis l’hôte. La version utilisée pour valider le lab est 8.18.0. |

**Outils gérés par mise** — Kind `0.32.0`, kubectl `1.36.2`, Helm `4.1.4` et Helmfile `1.8.7`. La commande `mise install` utilise le répertoire d’outils habituel de mise. Les versions sont déclarées dans [mise.toml](mise.toml).

Le premier lancement nécessite un accès Internet pour télécharger les outils, les CRD Gateway API, les charts et les images.

## Déployer

Après avoir cloné le dépôt, ouvrir un terminal à sa racine. Vérifier que le moteur Docker répond sur le contexte utilisé par le lab. Pour choisir un autre contexte local, exporter `LAB_DOCKER_CONTEXT` dans ce terminal.

```bash
docker --context "${LAB_DOCKER_CONTEXT:-default}" info
```

Au premier lancement, mise génère `.lab/config.env` avant de créer Kind. Le fichier contient le sous-réseau du bridge Docker interne (`METALLB_SUBNET`) et les deux IP dédiées (`TENANT_A_IP`, `TENANT_B_IP`). Le script choisit un /29 libre en consultant les réseaux Docker et les routes IPv4 de l’hôte. Si le bridge du lab existe déjà, il reprend son sous-réseau et ses réservations.

```bash
mise trust
mise install
mise run
```

Pour personnaliser les IP avant le premier déploiement, exécuter `mise run config`, modifier `.lab/config.env`, puis lancer `mise run up`. Les lancements suivants valident le fichier et conservent les valeurs choisies. Si elles diffèrent du bridge en service, la préparation s’arrête avant de toucher au cluster.

Docker réserve les deux IP avec `--aux-address`. Dans `.lab/config.env`, `KIND_INTERFACE` désigne l’interface principale déjà présente dans les nœuds (par défaut `eth0`). `METALLB_INTERFACE` choisit le nom de la seconde interface (par défaut `vip0`) lorsque Docker raccorde le worker au bridge. Choisir ce nom avant le premier raccordement. MetalLB y annonce les IP pour les requêtes provenant de l’hôte Linux.

Le kubeconfig du cluster est dans `.lab/kubeconfig`. Les images et les conteneurs sont stockés par Docker.

`mise run` exécute la tâche `up`. Elle crée le cluster `capsule-lab` avec un control-plane et un worker, installe les CRD Gateway API, puis déploie Cilium, Capsule et MetalLB dans l’ordre déclaré dans [helmfile.yaml](helmfile.yaml).

Le namespace de chaque tenant est créé sous l’identité de son propriétaire. Une fois que Capsule lui a attribué le label du tenant, mise applique la Gateway, le Deployment, le Service et la HTTPRoute avec Kustomize. Chaque Gateway expose son Service LoadBalancer sur sa propre IP et accepte uniquement les routes de son namespace (`allowedRoutes.namespaces.from: Same`). Le rôle local `gateway-manager` autorise le propriétaire à gérer les Gateways et les HTTPRoutes de son namespace. Les hôtes et les réponses HTTP de chaque tenant se trouvent dans [tenant-a](manifests/tenant-a/) et [tenant-b](manifests/tenant-b/).

Relancer `mise run up` reprend le déploiement sur le cluster existant. Mise appelle les scripts dans l’ordre suivant. [Configuration réseau](scripts/config.py) · [Préparation de Kind](scripts/cluster.sh) · [Installation des contrôleurs](scripts/controllers.sh) · [Déploiement des tenants](scripts/tenants.sh) · [Tests HTTP et contrôles de droits](scripts/test.sh)

Les [pools MetalLB](manifests/metallb.yaml.in) contiennent chacun une IP et autorisent uniquement le namespace correspondant. Chaque Gateway demande son pool par l’annotation `metallb.io/address-pool` de son Service.

Le label `capsule-lab/network-isolation: "enabled"` dans chaque `tenant.yaml` active la [règle commune](manifests/tenant-isolation.yaml). Capsule réplique la CiliumNetworkPolicy `namespace-isolation` dans chaque namespace actuel ou futur de ces tenants. Elle autorise les échanges entre Pods du namespace et les requêtes DNS vers CoreDNS sur le port 53 (UDP et TCP). La [policy de l’application](manifests/hello/network-policy.yaml) autorise l’identité Cilium `ingress` à joindre les Pods `app: hello` sur TCP 8080 pour servir les Gateways. Les autres sorties des Pods, y compris vers Internet et vers les Pods de l’autre tenant, sont bloquées par défaut.

## Tester depuis l’hôte

Les noms en `.localhost` se résolvent normalement vers la boucle locale. Utiliser `--resolve` pour joindre la VIP tout en conservant le nom HTTP du tenant.

```bash
source .lab/config.env
curl -4fsS --noproxy '*' --resolve "tenant-a.localhost:80:$TENANT_A_IP" http://tenant-a.localhost/
# Hello from tenant-a
curl -4fsS --noproxy '*' --resolve "tenant-b.localhost:80:$TENANT_B_IP" http://tenant-b.localhost/
# Hello from tenant-b
```

Le test automatisé vérifie que Cilium a programmé les deux Gateways, accepté les deux routes et résolu leurs références. Il compare le contenu de chaque réponse HTTP et vérifie les droits de chaque propriétaire dans les deux namespaces. Un Pod de test temporaire dans chaque namespace appelle ensuite son propre Service par son nom DNS et vérifie que la connexion à la ClusterIP du Service de l’autre tenant expire.

```bash
mise run test
```

## Observer Capsule et les routes

```bash
mise exec -- kubectl get nodes
mise exec -- kubectl get tenants
mise exec -- kubectl get namespaces -L capsule.clastix.io/tenant
mise exec -- kubectl get gateway,httproute -A
mise exec -- kubectl -n tenant-a-hello describe gateway gateway
```

Pour voir la différence de droits, exécuter la même consultation avec l’identité du propriétaire A dans chacun des namespaces. La première commande liste son pod. La deuxième renvoie `Forbidden`.

```bash
mise exec -- kubectl --as=owner-tenant-a --as-group=projectcapsule.dev --as-group=system:authenticated get pods -n tenant-a-hello
mise exec -- kubectl --as=owner-tenant-a --as-group=projectcapsule.dev --as-group=system:authenticated get pods -n tenant-b-hello
```

## Supprimer le cluster

```bash
mise run down
```

Cette commande supprime les deux nœuds Kind et les données Kubernetes du lab, puis supprime le bridge interne du lab. Les outils installés par mise restent disponibles pour le prochain déploiement.

Documentation des projets — [Pools MetalLB](https://metallb.io/configuration/_advanced_ipaddresspool_configuration/) · [Cilium sur Kind](https://docs.cilium.io/en/stable/installation/kind/) · [Gateway API dans Cilium](https://docs.cilium.io/en/stable/network/servicemesh/gateway-api/gateway-api/) · [Prise en main de Capsule](https://projectcapsule.dev/docs/quickstart/)
