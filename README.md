# Tester Capsule sur Kind avec Cilium Gateway API

Ce lab fait passer deux requêtes HTTP par la même adresse locale. Cilium lit le nom d’hôte et dirige chaque requête vers le service `hello` du tenant correspondant. Capsule rattache les namespaces aux tenants et gère les droits de leurs propriétaires.

| Tenant Capsule | Propriétaire | Namespace | URL depuis l’hôte |
| --- | --- | --- | --- |
| `tenant-a` | `owner-tenant-a` | `tenant-a-hello` | `http://tenant-a.localhost:8080/` |
| `tenant-b` | `owner-tenant-b` | `tenant-b-hello` | `http://tenant-b.localhost:8080/` |

## Outils à installer sur la machine hôte

Le lab a été testé sur **Linux x86-64 avec cgroup v2**. Avant de commencer, vérifier que les outils suivants sont disponibles sur la machine.

| Outil | Utilisation |
| --- | --- |
| Git | Cloner le dépôt. |
| Bash, sed et grep | Exécuter le lanceur et les scripts du projet. Ces outils sont généralement fournis par la distribution. |
| Docker Engine et sa CLI `docker` | Lancer les deux nœuds Kind. Utiliser un moteur local démarré en mode rootful, accessible au compte qui lance le lab. Cilium a besoin de conteneurs privilégiés pour charger ses programmes eBPF. |
| mise | Fournir les versions des outils Kubernetes prévues par le projet. [Guide de mise](https://mise.jdx.dev/getting-started.html) |
| curl | Tester les deux routes HTTP depuis l’hôte. La version utilisée pour valider le lab est 8.18.0. |

**Outils gérés par mise dans le projet** — Kind `0.32.0`, kubectl `1.36.2` et Helm `4.1.4`. La commande `./lab install` les place dans `.lab/mise/`. Les versions sont déclarées dans [mise.toml](mise.toml).

Cilium, Capsule et les ressources Gateway API sont déployés dans le cluster par `./lab run up`. Le premier lancement nécessite un accès Internet pour télécharger les outils, les charts et les images.

## Déployer

Après avoir cloné le dépôt, ouvrir un terminal à sa racine. Vérifier que le moteur Docker répond sur le contexte utilisé par le lab. Pour choisir un autre contexte local, exporter `LAB_DOCKER_CONTEXT` dans ce terminal.

```bash
docker --context "${LAB_DOCKER_CONTEXT:-default}" info
```

Le port `127.0.0.1:8080` doit être libre. Si besoin, choisir un autre port avant le déploiement avec `export LAB_HTTP_PORT=18080`. Pour lancer une deuxième copie du lab sur la même machine, lui attribuer aussi un nom distinct avec `export LAB_CLUSTER=capsule-lab-2`. Garder ces variables dans le même terminal pour le déploiement, les tests et la suppression. Les exemples ci-dessous utilisent les valeurs par défaut.

```bash
./lab trust
./lab install
./lab run up
```

Le kubeconfig du cluster est dans `.lab/kubeconfig`. Les images et les conteneurs sont stockés par Docker.

`up` crée le cluster `capsule-lab` avec un control-plane et un worker. Il installe les CRD Gateway API, Cilium en remplacement de kube-proxy, puis Capsule. Chaque propriétaire crée son namespace par impersonation. La Gateway `gateway-system/shared` écoute sur le worker et chaque listener accepte les routes du tenant portant le label Capsule correspondant. Les commandes de déploiement et de vérification s’affichent à l’exécution. Relancer `up` reprend sur le cluster existant.

## Tester depuis l’hôte

```bash
curl -4fsS --noproxy '*' http://tenant-a.localhost:8080/
# Hello from tenant-a
curl -4fsS --noproxy '*' http://tenant-b.localhost:8080/
# Hello from tenant-b
```

Avec un curl récent, les noms en `.localhost` aboutissent à la boucle locale. Pour afficher l’adresse de connexion et l’en-tête HTTP `Host`, ajouter `-v`. Si le résolveur de l’hôte ne reconnaît pas ces noms, cette commande permet de tester le routage indépendamment de la résolution.

```bash
curl --noproxy '*' --resolve tenant-a.localhost:8080:127.0.0.1 http://tenant-a.localhost:8080/
```

Le test automatisé vérifie que Cilium a programmé la Gateway, accepté les deux routes et résolu leurs références. Il compare le contenu de chaque réponse HTTP et vérifie les droits de chaque propriétaire dans les deux namespaces.

```bash
./lab run test
```

## Observer Capsule et les routes

```bash
./lab exec -- kubectl get nodes
./lab exec -- kubectl get tenants
./lab exec -- kubectl get namespaces -L capsule.clastix.io/tenant
./lab exec -- kubectl get gateway,httproute -A
./lab exec -- kubectl -n gateway-system describe gateway shared
```

Pour voir la différence de droits, exécuter la même consultation avec l’identité du propriétaire A dans chacun des namespaces. La première commande liste son pod. La deuxième renvoie `Forbidden`.

```bash
./lab exec -- kubectl --as=owner-tenant-a --as-group=projectcapsule.dev --as-group=system:authenticated get pods -n tenant-a-hello
./lab exec -- kubectl --as=owner-tenant-a --as-group=projectcapsule.dev --as-group=system:authenticated get pods -n tenant-b-hello
```

## Supprimer le cluster

```bash
./lab run down
```

Cette commande supprime les deux nœuds Kind et les données Kubernetes du lab, puis libère le port 8080. Les outils restent dans le projet pour le prochain `./lab run up`.

Les deux scripts contiennent toutes les commandes du lab. [Déploiement](scripts/up.sh) · [Vérifications](scripts/test.sh)

Documentation des projets — [Ports publiés avec Kind](https://kind.sigs.k8s.io/docs/user/configuration/#extra-port-mappings) · [Cilium sur Kind](https://docs.cilium.io/en/stable/installation/kind/) · [Gateway API dans Cilium](https://docs.cilium.io/en/stable/network/servicemesh/gateway-api/gateway-api/) · [Prise en main de Capsule](https://projectcapsule.dev/docs/quickstart/)
