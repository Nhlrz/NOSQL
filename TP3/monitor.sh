#!/usr/bin/env bash
# Affiche toutes les 5 s la répartition des données et l'état du balancer.
# À lancer dans un terminal pendant l'insertion : bash monitor.sh

while true; do
  clear
  date
  mongosh --port 27017 --quiet --eval '
    print("--- Balancer ---");
    printjson(db.adminCommand({balancerStatus: 1}));

    print("--- Chunks par shard ---");
    const ns = db.getSiblingDB("config").collections.findOne({_id: "mabasefilms.films"});
    if (ns) {
      db.getSiblingDB("config").chunks.aggregate([
        {$match: {uuid: ns.uuid}},
        {$group: {_id: "$shard", chunks: {$sum: 1}}},
        {$sort: {_id: 1}}
      ]).forEach(printjson);
    }

    print("--- Répartition des documents ---");
    db.getSiblingDB("mabasefilms").films.getShardDistribution();

    print("--- 5 dernières migrations (changelog) ---");
    db.getSiblingDB("config").changelog
      .find({what: /moveChunk\.(commit|from)/})
      .sort({time: -1}).limit(5)
      .forEach(e => print(e.time.toISOString(), e.what, e.ns, "->", JSON.stringify(e.details.to || "")));
  '
  sleep 5
done
