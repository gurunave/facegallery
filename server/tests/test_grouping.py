import numpy as np

from app.grouping import match_faces
from tests.conftest import identity, variant


def test_no_people_yet_means_all_new():
    assert match_faces([identity(1), identity(2)], [], np.zeros((0, 0)), 0.5) == [None, None]


def test_matches_closest_person_above_threshold():
    a, b = identity(1), identity(2)
    centroids = np.stack([a, b])
    assert match_faces([variant(b, 9), identity(3)], [10, 20], centroids, 0.5) == [20, None]


def test_one_person_used_once_per_photo():
    a = identity(1)
    # Two faces that both look like person 10: only the closer one joins them.
    close, far = variant(a, 5, noise=0.1), variant(a, 6, noise=0.5)
    assert match_faces([far, close], [10], np.stack([a]), 0.3) == [None, 10]
