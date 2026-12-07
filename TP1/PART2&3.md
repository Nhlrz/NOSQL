# Prise en main de MongoDB : base `lesfilms`

Base : `lesfilms` — collection : `films`

## Import de la collection

```bash
./mongoimport --db lesfilms --collection films films.json --jsonArray
```

Variante avec l'option `--file` (versions récentes des MongoDB Database Tools) :

```bash
mongoimport --db lesfilms --collection films --file films.json --jsonArray
```

Ensuite, ouvrir le shell et se placer dans la base :

```js
use lesfilms
```

---

## 1. Vérifier l'import (compter les documents)

```js
db.films.countDocuments()
// ou
db.films.find().count()
```

Le nombre retourné doit correspondre au nombre d'objets du tableau JSON de `films.json`.

---

## 2. Structure d'un document

```js
db.films.findOne()
```

Un document a cette forme :

```json
{
  "_id": "movie:11",
  "title": "La Guerre des étoiles",
  "year": 1977,
  "genre": "Aventure",
  "summary": "Il y a bien longtemps...",
  "country": "US",
  "director": { "_id": "artist:1", "last_name": "Lucas", "first_name": "George", "birth_date": 1944 },
  "actors": [ { "last_name": "Hamill", "first_name": "Mark", "birth_date": 1951 }, "..." ],
  "grades": [ { "note": 93, "grade": "C" }, "..." ]
}
```

- `_id` : identifiant texte du film (`movie:xx`)
- `director` : sous-document (avec son propre `_id` `artist:xx`)
- `actors` : tableau de sous-documents (sans `_id` dans ce jeu de données)
- `grades` : tableau de sous-documents `{ note, grade }`

---

## 3. Liste des films d'action

```js
db.films.find({ genre: "Action" })
```

## 4. Nombre de films d'action

```js
db.films.countDocuments({ genre: "Action" })
// ou
db.films.find({ genre: "Action" }).count()
```

## 5. Films d'action produits en France

```js
db.films.find({ genre: "Action", country: "FR" })
```

## 6. Films d'action produits en France en 1963

```js
db.films.find({ genre: "Action", country: "FR", year: 1963 })
```

Résultat attendu avec ce jeu de données : *Les tontons flingueurs*.

---

## 7. Projection : n'afficher que certains attributs

Films d'action réalisés en France, sans les `grades` (`0` = exclure le champ) :

```js
db.films.find({ genre: "Action", country: "FR" }, { grades: 0 })
```

## 8. Masquer l'identifiant

Films d'action français sans les identifiants :

```js
db.films.find({ genre: "Action", country: "FR" }, { _id: 0 })
```

## 9. Titres et grades des films d'action français, sans `_id`

```js
db.films.find(
  { genre: "Action", country: "FR" },
  { _id: 0, title: 1, grades: 1 }
)
```

---

## 10. Titres et notes des films d'action français avec une note > 10

```js
db.films.find(
  { genre: "Action", country: "FR", "grades.note": { $gt: 10 } },
  { _id: 0, title: 1, "grades.note": 1 }
)
```

> Remarque : la condition sur un tableau est satisfaite dès **qu'au moins un** élément la vérifie. Des films ayant aussi des notes ≤ 10 sont donc affichés.

## 11. Films d'action français n'ayant que des notes > 10

Il faut qu'**aucune** note ne soit ≤ 10 :

```js
db.films.find(
  { genre: "Action", country: "FR", "grades.note": { $not: { $lte: 10 } } },
  { _id: 0, title: 1, "grades.note": 1 }
)
```

Variante équivalente :

```js
db.films.find({
  genre: "Action",
  country: "FR",
  grades: { $not: { $elemMatch: { note: { $lte: 10 } } } }
})
```

---

## 12. Les différents genres

```js
db.films.distinct("genre")
```

## 13. Les différents grades attribués

```js
db.films.distinct("grades.grade")
```

---

## 14. Films où joue au moins un des artistes `artist:4`, `artist:18`, `artist:11`

```js
db.films.find({ "actors._id": { $in: ["artist:4", "artist:18", "artist:11"] } })
```

> Attention : dans le fichier fourni, les identifiants `artist:xx` n'existent que pour les **réalisateurs** (`director._id`). Les sous-documents de `actors` n'ont pas de champ `_id`, donc la requête ci-dessus ne renvoie rien sur ces données. Pour les réalisateurs :
>
> ```js
> db.films.find({ "director._id": { $in: ["artist:4", "artist:18", "artist:11"] } })
> ```
>
> Pour couvrir les deux cas :
>
> ```js
> db.films.find({
>   $or: [
>     { "actors._id":   { $in: ["artist:4", "artist:18", "artist:11"] } },
>     { "director._id": { $in: ["artist:4", "artist:18", "artist:11"] } }
>   ]
> })
> ```

---

## 15. Films sans résumé

Résumé vide ou absent :

```js
db.films.find({ $or: [ { summary: "" }, { summary: { $exists: false } }, { summary: null } ] })
```

Avec ce jeu de données : *Star Wars, épisode IX* (résumé vide).

---

## 16. Films tournés avec Leonardo DiCaprio en 1997

```js
db.films.find({
  year: 1997,
  actors: { $elemMatch: { first_name: "Leonardo", last_name: "DiCaprio" } }
})
```

Résultat attendu : *Titanic*.

## 17. Films tournés avec Leonardo DiCaprio **ou** en 1997

```js
db.films.find({
  $or: [
    { year: 1997 },
    { actors: { $elemMatch: { first_name: "Leonardo", last_name: "DiCaprio" } } }
  ]
})
```

Remonte tous les films de 1997 (ex. *Titanic*, *Le monde perdu : Jurassic Park*, *Starship Troopers*, *Jackie Brown*, *Volte/Face*…) ainsi que les autres films avec DiCaprio (*Inception*, *Django Unchained*, *The Revenant*…).
