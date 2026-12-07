# MongoDB : Replica Set, réponses

## Partie 1 : Compréhension de base

**1. Qu'est-ce qu'un Replica Set ?**
Un groupe de serveurs MongoDB (`mongod`) qui gardent tous la même copie des données. Un seul reçoit les écritures (le Primary), les autres (les Secondaries) les rejouent. Ça donne de la haute disponibilité : si un nœud tombe, un autre prend le relais.

**2. Rôle du Primary ?**
Il est le seul à accepter les écritures. Il les enregistre dans son oplog, et les Secondaries viennent les copier depuis là. Par défaut, les lectures passent aussi par lui.

**3. Rôle des Secondaries ?**
Ils maintiennent une copie à jour des données en rejouant l'oplog du Primary. Ils servent de sauvegarde en live, peuvent prendre le relais en cas de panne (élection) et, si on le souhaite, absorber des lectures.

**4. Pourquoi pas d'écriture sur un Secondary ?**
Pour éviter que deux nœuds acceptent des écritures différentes en même temps (conflits, divergence). Avec un seul point d'écriture, l'ordre des opérations est unique et les copies restent identiques.

**5. Cohérence forte ?**
Une lecture renvoie toujours la dernière écriture validée. Dans MongoDB, on l'obtient en lisant sur le Primary (`readPreference: "primary"`), idéalement avec `readConcern: "majority"` ou `"linearizable"`.

**6. `readPreference: "primary"` vs `"secondary"` ?**
- `primary` : on lit sur le Primary, donnée à jour (c'est le défaut).
- `secondary` : on lit sur un Secondary, la donnée peut avoir un peu de retard.

**7. Quand lire sur un Secondary malgré les risques ?**
Pour soulager le Primary avec des lectures lourdes (rapports, stats, exports, analytique) ou quand une donnée un peu ancienne ne gêne pas (catalogue, statistiques). On peut aussi lire sur un Secondary proche géographiquement pour réduire la latence.

## Partie 2 : Commandes & configuration

**8. Initialiser un Replica Set ?**
```js
rs.initiate({
  _id: "rs0",
  members: [
    { _id: 0, host: "localhost:27017" },
    { _id: 1, host: "localhost:27018" },
    { _id: 2, host: "localhost:27019" }
  ]
})
```
(les `mongod` doivent avoir été lancés avec `--replSet rs0`)

**9. Ajouter un nœud après coup ?**
```js
rs.add("localhost:27020")
```

**10. Afficher l'état du Replica Set ?**
```js
rs.status()
```

**11. Identifier le rôle d'un nœud ?**
Connecté au nœud :
```js
db.hello()        // champs isWritablePrimary, secondary, arbiterOnly
```
Ou dans `rs.status()`, le champ `stateStr` de chaque membre (`PRIMARY`, `SECONDARY`, `ARBITER`).

**12. Forcer le basculement du Primary ?**
```js
rs.stepDown()
```
Le Primary se met en retrait (60 s par défaut) et une élection a lieu.

## Partie 3 : Résilience et tolérance aux pannes

**13. Désigner un Arbitre, pourquoi ?**
```js
rs.addArb("localhost:27019")
```
Un arbitre ne stocke pas de données, il sert juste à voter. On le met pour avoir un nombre impair de votants (et donc une majorité possible) sans payer un vrai serveur de données en plus.

**14. Secondaire avec délai de réplication ?**
`slaveDelay` est l'ancien nom, aujourd'hui c'est `secondaryDelaySecs` (le nœud doit avoir `priority: 0`) :
```js
cfg = rs.conf()
cfg.members[1].priority = 0
cfg.members[1].secondaryDelaySecs = 120
rs.reconfig(cfg)
```
Sur les vieilles versions : `cfg.members[1].slaveDelay = 120`.

**15. Primary en panne et pas de majorité ?**
Aucune élection ne peut aboutir. Il n'y a plus de Primary, donc plus d'écriture possible. Les Secondaries restants restent en lecture seule (si la readPreference l'autorise).

**16. Comment est choisi le nouveau Primary ?**
Les Secondaries éligibles s'élisent par vote à la majorité. Les critères principaux : le nœud doit avoir des données suffisamment à jour (oplog le plus récent), puis la priorité la plus haute et la disponibilité de la majorité des votes. Un nœud avec `priority: 0` ne peut jamais devenir Primary.

**17. Qu'est-ce qu'une élection ?**
Le processus par lequel les membres votent pour désigner un nouveau Primary, déclenché quand le Primary est injoignable (plus de heartbeat pendant environ 10 s), après un `stepDown` ou une reconfiguration.

**18. Auto-dégradation du Replica Set ?**
Quand un Primary ne voit plus la majorité des nœuds, il se rétrograde tout seul en Secondary pour ne pas accepter d'écritures isolées. Ça arrive typiquement lors d'une partition réseau ou de la perte de plusieurs nœuds.

**19. Pourquoi un nombre impair de nœuds ?**
Pour toujours pouvoir dégager une majorité et éviter les égalités de votes. Par exemple avec 4 nœuds, la majorité est 3 : on tolère 1 panne, comme avec 3 nœuds, mais en payant un serveur de plus.

**20. Conséquences d'une partition réseau ?**
Le côté qui garde la majorité peut élire (ou garder) un Primary et continuer à fonctionner. L'autre côté ne peut plus écrire : l'ancien Primary se rétrograde. Quand le réseau revient, les nœuds minoritaires se resynchronisent (avec éventuellement un rollback de leurs écritures non répliquées).

## Partie 4 : Scénarios pratiques

**21. 27017 (Primary), 27018 (Secondary), 27019 (Arbitre) : le Primary tombe ?**
Il reste 2 votants sur 3, donc une majorité. L'arbitre vote pour 27018, qui devient Primary. L'arbitre ne pouvant pas porter de données, 27018 est le seul candidat. Le service continue, mais sans aucune redondance de données : si 27018 tombe aussi, c'est fini.

**22. Secondary avec `slaveDelay` de 120 s : utilité ?**
Il garde une copie de la base telle qu'elle était il y a 2 minutes. C'est un filet de sécurité contre les erreurs humaines : un `drop` accidentel, un `deleteMany` mal filtré ou un déploiement qui corrompt les données se répliquent immédiatement sur les autres nœuds, mais pas encore sur celui-ci. On peut y récupérer les données avant qu'elles soient écrasées. En pratique on prend un délai plus long (1 h ou plus).

**23. Lecture toujours à jour même en cas de bascule ?**
- `readPreference: "primary"`
- `readConcern: "majority"` (ou `"linearizable"` pour la garantie la plus forte, plus lent)
- `writeConcern: { w: "majority", j: true }`

**24. Écriture confirmée par au moins 2 nœuds ?**
```js
db.coll.insertOne({ ... }, { writeConcern: { w: 2 } })
```
(ou `w: "majority"` sur un Replica Set de 3 nœuds)

**25. Lecture obsolète sur un Secondary ?**
La réplication est asynchrone : le Secondary a un petit retard sur le Primary, donc il peut renvoyer une ancienne valeur. Pour l'éviter : lire sur le Primary (`readPreference: "primary"`), ou utiliser `readConcern: "majority"` avec des écritures en `w: "majority"`, ou des sessions causales.

**26. Quel nœud est Primary ?**
```js
rs.isMaster()      // ancien, champ "primary"
db.hello().primary
rs.status().members.filter(m => m.stateStr === "PRIMARY")
```

**27. Bascule manuelle sans interruption majeure ?**
Choisir un moment calme, vérifier que les Secondaries sont à jour (`rs.status()`), puis :
```js
rs.stepDown(60)
```
Une élection se fait en quelques secondes. Pendant ce temps les écritures échouent brièvement, d'où l'intérêt des retryable writes côté driver, qui réessaient automatiquement. Pour privilégier un nœud précis, on peut lui monter la priorité.

**28. Ajouter un nouveau Secondary à chaud ?**
1. Installer et lancer le nouveau `mongod` avec `--replSet rs0`.
2. Sur le Primary : `rs.add("hote:27020")`.
3. Le nœud fait une synchro initiale puis passe en `SECONDARY` (suivre avec `rs.status()`).

**29. Retirer un nœud défectueux ?**
```js
rs.remove("localhost:27019")
```

**30. Secondary caché, pourquoi ?**
```js
cfg = rs.conf()
cfg.members[2].hidden = true
cfg.members[2].priority = 0
rs.reconfig(cfg)
```
Il réplique normalement mais les clients ne le voient pas et ne lisent pas dessus. Pratique pour des sauvegardes, des rapports ou de l'analytique sans perturber l'application.

**31. Rendre un nœud Primary préféré ?**
```js
cfg = rs.conf()
cfg.members[0].priority = 10
rs.reconfig(cfg)
```
Plus la priorité est haute, plus le nœud est favorisé aux élections.

**32. Vérifier le délai de réplication ?**
```js
rs.printSecondaryReplicationInfo()
```
(`rs.printSlaveReplicationInfo()` sur les anciennes versions). On peut aussi comparer `optimeDate` de chaque membre dans `rs.status()`.

## Questions complémentaires

**33. `rs.freeze()` ?**
```js
rs.freeze(120)
```
Empêche un nœud de se présenter à une élection pendant 120 s. Utile quand on fait de la maintenance sur un Secondary et qu'on ne veut pas qu'il devienne Primary, ou après un `stepDown` pour que l'élection se fasse sur un autre nœud.

**34. Redémarrer sans perdre la configuration ?**
La configuration du Replica Set est stockée dans la base (`local.system.replset`) de chaque nœud. Il suffit de relancer les `mongod` avec le même `--replSet` et le même `dbpath` : pas besoin de refaire `rs.initiate()`. Idéalement on redémarre les Secondaries d'abord, puis on fait un `stepDown` du Primary et on le redémarre en dernier.

**35. Surveiller la réplication en temps réel ?**
- `rs.status()` régulièrement (état, `optimeDate`, `lastHeartbeat`).
- `rs.printSecondaryReplicationInfo()` pour le retard.
- `db.getReplicationInfo()` pour la taille et la fenêtre de l'oplog.
- Les logs `mongod` (`tail -f mongod.log`) pour voir les élections et resynchros, ou `mongostat` / `mongotop`.

**37. Qu'est-ce qu'un Arbitre, pourquoi sans données ?**
C'est un membre qui ne fait que voter aux élections. Il ne stocke pas de données car son seul rôle est de départager les votes : ça le rend très léger (pas de disque ni de RAM à prévoir). Inconvénient : il n'apporte aucune redondance des données.

**38. Vérifier la latence de réplication ?**
Avec `rs.printSecondaryReplicationInfo()`, ou en comparant le `optimeDate` du Primary à celui de chaque Secondary dans `rs.status()`.

**39. Commande pour afficher le retard ?**
```js
rs.printSecondaryReplicationInfo()
```
Elle affiche pour chaque Secondary « X secs (Y hrs) behind the primary ».

**40. Réplication asynchrone vs synchrone ?**
- Synchrone : le Primary attend que les copies aient confirmé avant de répondre au client (cohérence forte, mais plus lent).
- Asynchrone : le Primary répond tout de suite, les copies suivent ensuite (plus rapide, mais léger retard possible).

MongoDB réplique de façon **asynchrone**, mais on peut obtenir un comportement proche du synchrone avec un `writeConcern` de type `w: "majority"`.

**41. Modifier la configuration sans redémarrer ?**
Oui, avec `rs.reconfig(cfg)` depuis le Primary (priorités, votes, hidden, délai, ajout ou retrait de membres). Une élection peut parfois avoir lieu pendant le changement. Seuls certains paramètres de lancement (comme le nom du Replica Set) demandent un redémarrage.

**42. Secondary en retard de plusieurs minutes ?**
Il renvoie des données plus anciennes en lecture. Tant que le retard reste dans la fenêtre de l'oplog, il rattrape tout seul. Si le retard dépasse la taille de l'oplog, le nœud est « trop vieux » (stale) et doit faire une resynchro complète. Il est aussi moins bon candidat à une élection.

**43. Conflits de données lors de la réplication ?**
Il n'y en a normalement pas, puisqu'un seul nœud accepte les écritures et que les autres rejouent son oplog dans l'ordre. Le seul cas : un ancien Primary isolé a écrit des données non répliquées. Au retour, MongoDB fait un **rollback** de ces écritures pour s'aligner sur le nouveau Primary.

**44. Plusieurs Primary en même temps ?**
Non. Un Primary n'existe que s'il a la majorité des votes, et il ne peut y avoir qu'une majorité à la fois. Un ancien Primary isolé se rétrograde tout seul (voir question 18). Il peut y avoir un bref moment où un ancien Primary ne sait pas encore qu'il l'est plus, mais ses écritures n'obtiendront pas la majorité et seront annulées.

**45. Pourquoi ne pas écrire sur un Secondary, même avec la lecture préférée secondaire ?**
`readPreference` ne concerne que les **lectures**. Les écritures partent toujours vers le Primary, et un Secondary refuse de toute façon les écritures (il est en lecture seule). Tenter d'écrire dessus donnerait une erreur `not primary`, et casserait la cohérence de la réplication.

**46. Conséquences d'un réseau instable ?**
Des heartbeats perdus provoquent des élections inutiles (le Primary change souvent), des périodes sans Primary donc des écritures qui échouent, du retard de réplication, des rollbacks et des latences plus élevées. Pour limiter les dégâts : activer les retryable writes, bien régler `electionTimeoutMillis` et placer les nœuds sur un réseau fiable.
