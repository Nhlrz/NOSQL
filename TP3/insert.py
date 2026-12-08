"""Insère des films générés aléatoirement dans mabasefilms.films, via le mongos.

Usage :
    pip install pymongo
    python insert_films.py              # 1 000 000 films, insertion par lots de 1000
    python insert_films.py 200000 1     # 200 000 films, un par un (comme dans le TP)
"""
import random
import string
import sys
import time

from pymongo import MongoClient

NB_FILMS = int(sys.argv[1]) if len(sys.argv) > 1 else 1_000_000
BATCH = int(sys.argv[2]) if len(sys.argv) > 2 else 1000

GENRES = ["Action", "Drame", "Comédie", "Science-Fiction", "Horreur",
          "Aventure", "Thriller", "Western", "Crime", "Romance"]
PAYS = ["FR", "US", "GB", "IT", "JP", "DE", "ES", "CA"]


def mot(n):
    return "".join(random.choices(string.ascii_lowercase, k=n)).capitalize()


def film():
    return {
        "titre": f"{mot(random.randint(4, 9))} {mot(random.randint(3, 8))} {random.randint(0, 99999)}",
        "annee": random.randint(1920, 2025),
        "genre": random.choice(GENRES),
        "pays": random.choice(PAYS),
        "note": random.randint(0, 100),
    }


client = MongoClient("localhost", 27017)
films = client["mabasefilms"]["films"]

debut = time.time()
lot = []
for i in range(1, NB_FILMS + 1):
    if BATCH == 1:
        films.insert_one(film())
    else:
        lot.append(film())
        if len(lot) == BATCH:
            films.insert_many(lot, ordered=False)
            lot = []
    if i % 10000 == 0:
        print(f"{i} films insérés ({time.time() - debut:.0f}s)")

if lot:
    films.insert_many(lot, ordered=False)

print(f"Terminé : {NB_FILMS} films en {time.time() - debut:.0f}s")
