"""Assigning faces to people."""
import numpy as np


def match_faces(
    embeddings: list[np.ndarray],
    person_ids: list[int],
    centroids: np.ndarray,
    threshold: float,
) -> list[int | None]:
    """Match each face of one photo to an existing person, or None for a new person.

    centroids holds one L2-normalised average embedding per person (rows aligned with
    person_ids). Best matches are taken first, and each person is used at most once per
    photo, since one person cannot appear twice in the same picture.
    """
    result: list[int | None] = [None] * len(embeddings)
    if not embeddings or len(person_ids) == 0:
        return result
    sims = np.stack(embeddings) @ centroids.T  # faces x persons
    pairs = [
        (sims[f, p], f, p)
        for f in range(sims.shape[0])
        for p in range(sims.shape[1])
        if sims[f, p] >= threshold
    ]
    pairs.sort(reverse=True)
    used_faces: set[int] = set()
    used_persons: set[int] = set()
    for _, f, p in pairs:
        if f in used_faces or p in used_persons:
            continue
        result[f] = person_ids[p]
        used_faces.add(f)
        used_persons.add(p)
    return result


def normalise(v: np.ndarray) -> np.ndarray:
    n = np.linalg.norm(v, axis=-1, keepdims=True)
    return v / np.where(n == 0, 1, n)
