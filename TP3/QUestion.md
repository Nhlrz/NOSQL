# TP Sharding MongoDB

## Fichiers fournis

| Fichier | Rôle |
|---|---|
| `setup_cluster.sh` | Crée les dossiers, lance config server, 2 shards et mongos, initialise les replica sets, active le sharding |
| `insert_films.py` | Insère des films aléatoires (par lots, ou un par un) |
| `monitor.sh` | Affiche en direct les chunks par shard, le balancer et les dernières migrations |
| `stop_cluster.sh` | Arrête tout proprement |

Prérequis : `mongod`, `mongos` et `mongosh` dans le PATH, et `pip install pymongo`.

## Mise en place

Le plus simple : `bash setup_cluster.sh`. Voici ce que le script fait, à la main (un terminal par processus).

**1. Dossiers**
```bash
mkdir configsvrdb serv1 serv2
```

**2. Config server + initialisation de son replica set**
```bash
mongod --configsvr --replSet replicaconfig --dbpath configsvrdb --port 27019
```
```js
// mongosh --port 27019
rs.initiate({ _id: "replicaconfig", configsvr: true,
              members: [{ _id: 0, host: "localhost:27019" }] })
```

**3. Les deux shards + leurs replica sets**
```bash
mongod --replSet replicashard1 --dbpath serv1/ --shardsvr --port 20004
mongod --replSet replicashard2 --dbpath serv2/ --shardsvr --port 20005
```
```js
// mongosh --port 20004
rs.initiate({ _id: "replicashard1", members: [{ _id: 0, host: "localhost:20004" }] })
// mongosh --port 20005
rs.initiate({ _id: "replicashard2", members: [{ _id: 0, host: "localhost:20005" }] })
```

**4. Le routeur** (une fois le config server prêt)
```bash
mongos --configdb replicaconfig/localhost:27019
```
Il écoute sur 27017 par défaut. Sur les versions récentes, le config server doit être un replica set. Le mongos, lui, n'a pas besoin d'en être un (on en lance plusieurs en production pour la dispo, mais ils sont indépendants).

**5. Ajouter les shards, activer le sharding** (`mongosh --port 27017`)
```js
sh.addShard("replicashard1/localhost:20004")
sh.addShard("replicashard2/localhost:20005")
sh.enableSharding("mabasefilms")
sh.shardCollection("mabasefilms.films", { "titre": 1 })
```

**6. Insérer et observer**
```bash
python insert_films.py            # dans un terminal
bash monitor.sh                   # dans un autre
```

> Astuce : avec les chunks de 128 Mo par défaut, un million de petits films ne produit presque aucun chunk et donc aucune migration visible. Le script passe la taille à 1 Mo pour voir le balancer travailler. Sur MongoDB 6.0.3 et plus, le balancer raisonne en volume de données par shard et non plus en nombre de chunks : il faut un écart suffisant entre les shards pour qu'il bouge.

Pour comparer, on peut refaire le test avec une clé hachée : `sh.shardCollection("mabasefilms.films", { titre: "hashed" })`.

---

## Questions

**1. Qu'est-ce que le sharding et pourquoi l'utiliser ?**
C'est le découpage d'une collection en morceaux répartis sur plusieurs serveurs (les shards). On l'utilise quand une seule machine ne suffit plus : trop de données pour le disque, trop de lectures/écritures pour le CPU ou la RAM. C'est du scaling horizontal (on ajoute des machines) plutôt que vertical (une plus grosse machine).

**2. Sharding vs réplication ?**
- Réplication : chaque nœud a **toutes** les données. Ça sert à la haute disponibilité et à la copie de sécurité.
- Sharding : chaque shard a **une partie** des données. Ça sert à la capacité et à la performance.

Les deux se combinent : chaque shard est lui-même un replica set.

**3. Composants d'une architecture shardée ?**
- **Shards** : stockent les données (chacun un replica set).
- **Config servers** : stockent les métadonnées du cluster (un replica set).
- **mongos** : routeur par lequel passent les clients.

**4. Responsabilités des config servers (CSRS) ?**
Ils savent quel intervalle de clés (chunk) est sur quel shard, la liste des shards, les collections shardées, la configuration du balancer et l'historique des migrations. S'ils sont indisponibles, les métadonnées ne peuvent plus changer (plus de split ni de migration) et un mongos qui redémarre ne peut plus s'initialiser. D'où l'obligation de les répliquer.

**5. Rôle du mongos ?**
Il est le point d'entrée des clients. Il lit les métadonnées (en cache), envoie chaque requête au bon shard (ou à tous), puis assemble les résultats. Il ne stocke aucune donnée. Pour l'application, le cluster ressemble à une seule base.

**6. Sur quel shard un document est-il stocké ?**
Selon la valeur de sa clé de sharding. Chaque chunk couvre un intervalle de valeurs et appartient à un shard : le mongos cherche dans les métadonnées quel chunk contient la valeur du document, donc quel shard. En sharding haché, c'est le hash de la clé qui est comparé aux intervalles.

**7. Qu'est-ce que la clé de sharding, pourquoi est-elle essentielle ?**
C'est le champ (ou les champs) qui décide de la répartition. Elle détermine à la fois l'équilibrage des données et l'efficacité des requêtes : une mauvaise clé, et un seul shard encaisse tout, ou chaque requête interroge tous les shards. Elle est difficile à changer (possible depuis la 5.0 avec `reshardCollection`, mais coûteux).

**8. Critères d'une bonne clé ?**
- **Cardinalité élevée** : beaucoup de valeurs différentes, sinon les chunks ne peuvent plus se découper.
- **Bonne répartition** (fréquence) : pas de valeur surreprésentée.
- **Pas monotone** : éviter les valeurs toujours croissantes (dates, ObjectId).
- **Utilisée dans les requêtes** : pour cibler un seul shard.

**9. Qu'est-ce qu'un chunk ?**
Un intervalle contigu de valeurs de la clé de sharding (par exemple de "A" à "F"). C'est l'unité de répartition : MongoDB déplace des chunks entiers d'un shard à l'autre. La taille par défaut est de 128 Mo (64 Mo avant la 6.0).

**10. Le splitting ?**
Quand un chunk dépasse la taille maximale, il est coupé en deux (ou plus) à une valeur de la clé. Le split ne déplace aucune donnée, il modifie seulement les métadonnées. Un chunk dont toutes les documents ont la même valeur de clé ne peut pas être coupé (« jumbo chunk »).

**11. Que fait le balancer ?**
Il équilibre la répartition entre les shards en déplaçant des chunks du shard le plus chargé vers le moins chargé. Il tourne sur le primary du config server.

**12. Quand et comment déplace-t-il des chunks ?**
Quand l'écart entre shards dépasse un seuil (en nombre de chunks avant la 6.0.3, en volume de données ensuite). Une migration copie les documents du chunk vers le shard cible, rattrape les écritures survenues entre-temps, puis met à jour les métadonnées sur le config server. Le source supprime ensuite ses copies. Un seul chunk migre à la fois par shard, et on peut limiter le balancer à une fenêtre horaire. Voir `sh.getBalancerState()`, `sh.stopBalancer()`, `sh.startBalancer()`.

**13. Qu'est-ce qu'un hot shard, comment l'éviter ?**
Un shard qui reçoit beaucoup plus de trafic que les autres. Pour l'éviter : clé à forte cardinalité, clé hachée, ou clé composée qui répartit bien les écritures. Il faut aussi pré-découper la collection (`presplit`) avant une grosse charge si besoin.

**14. Problèmes d'une clé monotone ?**
Toutes les nouvelles écritures tombent dans le dernier chunk, donc sur un seul shard, qui devient le hot shard. Le balancer doit ensuite redéplacer les chunks en continu. Les autres shards restent peu utilisés. Solutions : clé hachée, ou clé composée avec un préfixe bien réparti.

**15. Activer le sharding sur une base et une collection ?**
```js
sh.enableSharding("mabasefilms")
sh.shardCollection("mabasefilms.films", { titre: 1 })
```
La collection doit avoir un index commençant par la clé (créé automatiquement si elle est vide). Sur les versions récentes, `enableSharding` est facultatif (le `shardCollection` suffit), mais il reste utilisable.

**16. Ajouter un shard ?**
Démarrer un nouveau replica set avec `--shardsvr`, puis depuis le mongos :
```js
sh.addShard("replicashard3/host3:20006")
```
Le balancer migre ensuite progressivement des chunks vers lui.

**17. Vérifier l'état du cluster ?**
```js
sh.status()                          // vue d'ensemble : shards, bases, chunks, balancer
db.films.getShardDistribution()      // données et documents par shard
sh.getBalancerState()                // balancer activé ?
sh.isBalancerRunning()               // une migration est-elle en cours ?
db.adminCommand({ listShards: 1 })
db.getSiblingDB("config").changelog.find().sort({ time: -1 })   // historique des splits/migrations
```

**18. Quand utiliser une clé hachée ?**
Quand la clé est monotone (ObjectId, timestamp) ou que l'on veut une répartition uniforme des écritures. Inconvénient : les requêtes par plage (`$gt`, `$lt`) deviennent des requêtes sur tous les shards. Les recherches par égalité restent ciblées.

**19. Quand utiliser une clé par intervalles (ranged) ?**
Quand les requêtes portent souvent sur des plages (dates, noms, codes) : les documents proches restent sur le même shard, donc ces requêtes ciblent peu de shards. À condition que la clé soit bien répartie (sinon hot shard).

**20. Zone sharding, son intérêt ?**
On associe des intervalles de clés à des zones, et des zones à des shards. Utile pour placer les données selon la géographie (données européennes sur des serveurs en Europe, pour la latence ou la conformité RGPD) ou selon le matériel (données récentes sur des SSD, anciennes sur des disques lents).
```js
sh.addShardToZone("replicashard1", "EU")
sh.updateZoneKeyRange("mabasefilms.films", { pays: "EU" }, { pays: "EU\uffff" }, "EU")
```
(exemple pour une clé commençant par `pays`)

**21. Requêtes multi-shards ?**
Si la requête contient la clé de sharding, le mongos la dirige vers le(s) seul(s) shard(s) concerné(s) (requête ciblée). Sinon il l'envoie à tous (scatter-gather), chaque shard répond, puis le mongos fusionne, trie et applique le `limit`. Les agrégations sont découpées entre shards et mongos.

**22. Optimiser les performances en environnement shardé ?**
- Inclure la clé de sharding dans les filtres pour cibler un seul shard.
- Choisir la clé en fonction des requêtes les plus fréquentes.
- Créer des index adaptés (chaque shard a ses index).
- Utiliser des requêtes couvertes et des projections.
- Éviter les gros `skip` et les tris globaux sans index.
- Insérer par lots (`insert_many`) et préséparer la collection pour les grosses charges.
- Vérifier avec `explain()` (stages `SINGLE_SHARD`, `SHARD_MERGE`).

**23. Un shard devient indisponible ?**
Si le shard est un replica set, une élection a lieu et le service reprend en quelques secondes. Si tout le shard est perdu, les données de ses chunks sont inaccessibles : les requêtes ciblant ces chunks échouent, celles qui touchent les autres shards fonctionnent. Les requêtes sur tous les shards renvoient une erreur (sauf si l'on accepte les résultats partiels avec `allowPartialResults`). D'où l'intérêt de répliquer chaque shard.

**24. Migrer une collection existante vers un schéma shardé ?**
1. Choisir la clé de sharding.
2. Créer un index sur cette clé (`db.films.createIndex({ titre: 1 })`), obligatoire si la collection n'est pas vide.
3. `sh.enableSharding(...)` puis `sh.shardCollection(...)`.
4. Le balancer répartit ensuite les chunks tout seul : prévoir du temps et de la bande passante.

Si la collection est déjà shardée avec une mauvaise clé : `db.adminCommand({ reshardCollection: "mabasefilms.films", key: { ... } })` (5.0+), ou `refineCollectionShardKey` pour ajouter un suffixe à la clé (4.4+).

**25. Outils et métriques de diagnostic ?**
- `sh.status()`, `getShardDistribution()`, `config.changelog`, `config.chunks`.
- `explain("executionStats")` pour voir combien de shards sont touchés.
- `db.currentOp()` et `db.serverStatus()` (connexions, opérations, `shardingStatistics`).
- `mongostat`, `mongotop` par shard.
- Logs de mongos et des shards (migrations, `moveChunk`, erreurs de split).
- Surveillance externe : MongoDB Atlas / Ops Manager / Cloud Manager, Prometheus + exporter.

Signes à surveiller : un shard avec beaucoup plus de chunks ou d'opérations que les autres (hot shard), des chunks « jumbo », des migrations qui échouent, des requêtes en scatter-gather trop fréquentes.
