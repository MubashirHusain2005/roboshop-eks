"""
Locust load test for Robot Shop, run from your own machine against the live site.

Install:   pip install locust
Web UI:    locust -f tests/load/locustfile.py --host https://mubashir2026.my.id
           then open http://localhost:8089
Headless:  locust -f tests/load/locustfile.py --host https://mubashir2026.my.id \
               --headless -u 20 -r 2 -t 3m --csv tests/load/results

Set CHECKOUT=0 to skip the shipping/payment flow (payment calls the external gateway).
"""
import os
import random

from locust import HttpUser, between, task

CHECKOUT = os.getenv("CHECKOUT", "1") != "0"

# (country code, >=3 letter city prefix) pairs known to exist in the shipping DB
LOCATIONS = [("au", "ash"), ("au", "art")]


class Shopper(HttpUser):
    wait_time = between(1, 4)

    def on_start(self):
        self.uid = None
        self.products = []
        with self.client.get("/api/user/uniqueid", catch_response=True) as r:
            try:
                self.uid = r.json()["uuid"]
            except Exception:
                r.failure(f"no uuid in response: {r.text[:100]}")
        with self.client.get("/api/catalogue/products", catch_response=True) as r:
            try:
                self.products = r.json()
            except Exception:
                r.failure("products not JSON")

    def _product(self, in_stock=False):
        items = [p for p in self.products if not in_stock or p.get("instock", 0) > 0]
        return random.choice(items) if items else None

    @task(6)
    def browse(self):
        self.client.get("/", name="home")
        self.client.get("/api/catalogue/categories")
        p = self._product()
        if not p:
            return
        self.client.get(f"/api/catalogue/product/{p['sku']}", name="/api/catalogue/product/[sku]")
        self.client.get(f"/api/ratings/api/fetch/{p['sku']}", name="/api/ratings/api/fetch/[sku]")

    @task(3)
    def add_to_cart(self):
        p = self._product(in_stock=True)
        if not p or not self.uid:
            return
        self.client.get(f"/api/cart/add/{self.uid}/{p['sku']}/1", name="/api/cart/add/[id]/[sku]/1")
        self.client.get(f"/api/cart/cart/{self.uid}", name="/api/cart/cart/[id]")

    @task(1)
    def checkout(self):
        if not CHECKOUT or not self.uid:
            return
        # make sure there's something in the cart
        self.add_to_cart()

        code, text = random.choice(LOCATIONS)
        self.client.get("/api/shipping/codes")
        with self.client.get(f"/api/shipping/match/{code}/{text}",
                             name="/api/shipping/match/[code]/[text]", catch_response=True) as r:
            cities = r.json() if r.ok else []
            if not cities:
                r.failure("no matching cities")
                return
        city = random.choice(cities)

        r = self.client.get(f"/api/shipping/calc/{city['uuid']}", name="/api/shipping/calc/[uuid]")
        if not r.ok:
            return
        ship = r.json()
        ship["location"] = f"{code} {city['name']}"

        r = self.client.post(f"/api/shipping/confirm/{self.uid}", json=ship,
                             name="/api/shipping/confirm/[id]")
        if not r.ok:
            return
        cart = r.json()

        self.client.post(f"/api/payment/pay/{self.uid}", json=cart, name="/api/payment/pay/[id]")


# ##Command to run 

# locust -f tests/load/locustfile.py --host https://mubashir2026.my.id --headless -u 20 -r 2 -t 3m --csv tests/load/results