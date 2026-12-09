from concurrent.futures import ThreadPoolExecutor

from tests.conftest import identity, upload

RED = (255, 0, 0)


def test_parallel_reads_all_succeed(client, engine):
    # A page of thumbnails is fetched in parallel by the browser.
    engine.register(RED, [identity(i) for i in range(6)])
    faces = upload(client, RED).json()["faces"]
    urls = [f["thumb_url"] for f in faces] + ["/persons", "/photos"] * 3

    def get(url):
        return client.get(url).status_code

    with ThreadPoolExecutor(max_workers=12) as pool:
        for _ in range(15):
            assert set(pool.map(get, urls * 2)) == {200}
