#!/usr/bin/env python3
"""Builds the gym data from free-exercise-db (public domain, github.com/yuhonas/free-exercise-db).

Usage: build-exercise-data.py <free-exercise-db dist/exercises.json> <dir with downloaded photos> <commit sha>

- Resizes the start/end photos of the guided exercises into Ironloop/Resources/ExercisePhotos
  (existing ones are kept). Guided exercises promoted from the database keep their "db.<id>" id
  so plans and history that used them carry over.
- Writes Ironloop/Resources/exercise-db.json: every other exercise, trimmed, with photo paths
  that the app loads from GitHub (pinned to <commit sha>) on demand.
"""
import json, os, sys
from PIL import Image

src, photos, sha = sys.argv[1:4]
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
res = os.path.join(root, "Ironloop", "Resources")
photo_map = json.load(open(os.path.join(root, "scripts", "exercise-photo-map.json")))
db = json.load(open(src))

# Guided exercises: categories by main muscle group, photos bundled.
CATEGORY = {
    "goblet-squat": "legs", "bodyweight-squat": "legs", "leg-press": "legs", "db-romanian-deadlift": "legs",
    "glute-bridge": "legs", "db-bench-press": "chest", "push-up": "chest", "db-shoulder-press": "shoulders",
    "lat-pulldown": "back", "seated-cable-row": "back", "plank": "core", "dead-bug": "core",
    "barbell-back-squat": "legs", "barbell-deadlift": "back", "barbell-bench-press": "chest",
    "overhead-press": "shoulders", "barbell-row": "back", "pull-up": "back", "walking-lunge": "legs",
    "leg-curl": "legs", "leg-extension": "legs", "standing-calf-raise": "legs", "db-curl": "arms",
    "triceps-pushdown": "arms",
}
# Photo shown first: the plank's first photo is the kneeling setup, so lead with the hold.
LEAD_SECOND = {"plank", "db.Butterfly", "db.Smith_Machine_Squat", "db.Romanian_Deadlift"}

guided_path = os.path.join(res, "exercises.json")
guided = json.load(open(guided_path))
out_dir = os.path.join(res, "ExercisePhotos")
os.makedirs(out_dir, exist_ok=True)
for ex in guided:
    ex["category"] = CATEGORY.get(ex["id"], ex.get("category"))
    srcid = photo_map.get(ex["id"]) or ex["source"]
    names = []
    for n in (0, 1):
        name = f"{ex['id']}-{n}" if not ex["id"].startswith("db.") else f"g-{srcid}-{n}"
        dest = os.path.join(out_dir, name + ".jpg")
        names.append(name)
        if os.path.exists(dest):
            continue  # already bundled; keep the file as it is
        im = Image.open(os.path.join(photos, f"{srcid}_{n}.jpg")).convert("RGB")
        im.thumbnail((720, 720), Image.LANCZOS)
        im.save(dest, quality=78, optimize=True, progressive=True)
    ex["images"] = list(reversed(names)) if ex["id"] in LEAD_SECOND else names
    ex["source"] = srcid
json.dump(guided, open(guided_path, "w"), indent=2, ensure_ascii=False)
open(guided_path, "a").write("\n")

MUSCLE_GROUP = {
    "abdominals": "core", "quadriceps": "legs", "hamstrings": "legs", "glutes": "legs", "calves": "legs",
    "adductors": "legs", "abductors": "legs", "chest": "chest", "lats": "back", "middle back": "back",
    "lower back": "back", "traps": "back", "shoulders": "shoulders", "biceps": "arms", "triceps": "arms",
    "forearms": "arms", "neck": "other",
}
HOLD_WORDS = ("plank", "hold", "hang", "wall sit", "isometric", "l-sit", "bridge hold")
taken = {ex["source"] for ex in guided}

def measure(x):
    if x["category"] == "cardio":
        return "minutes"
    if x["category"] == "stretching":
        return "seconds"
    name = x["name"].lower()
    if any(w in name for w in HOLD_WORDS):
        return "seconds"
    if x.get("equipment") in ("body only", None, "bands", "foam roll", "exercise ball"):
        return "reps"
    return "weightReps"

def category(x):
    if x["category"] == "cardio":
        return "cardio"
    if x["category"] == "stretching":
        return "mobility"
    first = (x.get("primaryMuscles") or ["neck"])[0]
    return MUSCLE_GROUP.get(first, "other")

def title(s):
    return s[:1].upper() + s[1:]

out = []
for x in db:
    if x["id"] in taken:
        continue  # already a guided exercise
    m = measure(x)
    out.append({
        "id": "db." + x["id"],
        "name": x["name"],
        "category": category(x),
        "equipment": title(x.get("equipment") or "None"),
        "measure": m,
        "level": x.get("level"),
        "primaryMuscles": [title(p) for p in x.get("primaryMuscles", [])],
        "secondaryMuscles": [title(p) for p in x.get("secondaryMuscles", [])],
        "instructions": x.get("instructions", []),
        "images": x.get("images", []),
        "increment": 2.5 if m == "weightReps" else 0,
    })
out.sort(key=lambda e: e["name"].lower())
json.dump({"photoBase": f"https://raw.githubusercontent.com/yuhonas/free-exercise-db/{sha}/exercises/", "exercises": out},
          open(os.path.join(res, "exercise-db.json"), "w"), separators=(",", ":"), ensure_ascii=False)
print(len(guided), "guided,", len(out), "from the database")
