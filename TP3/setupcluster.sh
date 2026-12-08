#!/usr/bin/env bash
# Monte le cluster du TP : 1 config server, 2 shards, 1 mongos.
# Usage : bash setup_cluster.sh
# Prérequis : mongod, mongos et mongosh dans le PATH.

set -e

BASE="$HOME/tp_sharding"
mkdir -p "$BASE"/{configsvrdb,serv1,serv2,logs}
cd "$BASE"

# Attend qu'un mongod (port $1) soit PRIMARY
wait_primary() {
  until mongosh --port "$1" --quiet --eval 'quit(db.hello().isWritablePrimary ? 0 : 1)' >/dev/null 2>&1; do
    sleep 1
  done
}

echo "==> Démarrage du config server (27019)"
mongod --configsvr --replSet replicaconfig --dbpath configsvrdb \
       --port 27019 --bind_ip localhost --fork --logpath logs/configsvr.log

echo "==> Démarrage des shards (20004 et 20005)"
mongod --replSet replicashard1 --dbpath serv1 --shardsvr \
       --port 20004 --bind_ip localhost --fork --logpath logs/shard1.log
mongod --replSet replicashard2 --dbpath serv2 --shardsvr \
       --port 20005 --bind_ip localhost --fork --logpath logs/shard2.log

sleep 3

echo "==> Initialisation des replica sets"
mongosh --port 27019 --quiet --eval '
  rs.initiate({_id: "replicaconfig", configsvr: true,
               members: [{_id: 0, host: "localhost:27019"}]})'
mongosh --port 20004 --quiet --eval '
  rs.initiate({_id: "replicashard1",
               members: [{_id: 0, host: "localhost:20004"}]})'
mongosh --port 20005 --quiet --eval '
  rs.initiate({_id: "replicashard2",
               members: [{_id: 0, host: "localhost:20005"}]})'

wait_primary 27019
wait_primary 20004
wait_primary 20005

echo "==> Démarrage du mongos (27017)"
mongos --configdb replicaconfig/localhost:27019 \
       --port 27017 --bind_ip localhost --fork --logpath logs/mongos.log

sleep 5

echo "==> Configuration du sharding"
mongosh --port 27017 --quiet --eval '
  sh.addShard("replicashard1/localhost:20004");
  sh.addShard("replicashard2/localhost:20005");

  // Chunks de 1 Mo pour voir des migrations rapidement (défaut : 128 Mo)
  db.getSiblingDB("config").settings.updateOne(
    {_id: "chunksize"}, {$set: {value: 1}}, {upsert: true});

  sh.enableSharding("mabasefilms");
  sh.shardCollection("mabasefilms.films", {titre: 1});
  sh.status();
'

echo
echo "Cluster prêt. Se connecter au routeur : mongosh --port 27017"
echo "Logs et données dans : $BASE"
