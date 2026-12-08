#!/usr/bin/env bash

for port in 27017 20004 20005 27019; do
  echo "Arrêt du processus sur le port $port"
  mongosh --port "$port" --quiet --eval 'db.getSiblingDB("admin").shutdownServer({force: true})' >/dev/null 2>&1 || true
done
echo "Terminé."
