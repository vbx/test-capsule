# Tester Capsule sur Kind avec Cilium Gateway API

Ce lab fait passer deux requêtes HTTP par la même adresse locale. Cilium lit le nom d’hôte et dirige chaque requête vers le service `hello` du tenant correspondant. Capsule rattache les namespaces aux tenants et gère les droits de leurs propriétaires.

| Tenant Capsule | Propriétaire | Namespace | URL depuis l’hôte |
| --- | --- | --- | --- |
| `tenant-a` | `owner-tenant-a` | `tenant-a-hello` | `http://tenant-a.localhost:8080/` |
| `tenant-b` | `owner-tenant-b` | `tenant-b-hello` | `http://tenant-b.localhost:8080/` |

## Déployer

Le lab a été testé sur Linux x86-64 avec Bash, mise, curl et un moteur Docker local en mode rootful avec cgroup v2. Il faut pouvoir lancer des conteneurs Kind privilégiés pour que Cilium charge ses programmes eBPF. Le premier lancement nécessite un accès Internet pour télécharger les outils, les charts et les images. [Installer mise](https://mise.jdx.dev/getting-started.html)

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

`./lab` lance mise avec ses répertoires dans `.lab/mise/`. Les versions de Kind, kubectl et Helm sont fixées dans `mise.toml`. Le kubeconfig du cluster est dans `.lab/kubeconfig`. Les images et les conteneurs sont stockés par Docker.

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
