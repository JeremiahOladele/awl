#!/usr/bin/env python3
"""Exchange rates for the converter: fetched and kept in ~/.cache/awl/rates.json as
{"base": "USD", "time": unix seconds, "rates": {"EUR": 0.93, ...}, "source": name}.

  rates.py          fetch them now (ExchangeRate-API, 160+ currencies, daily; the European Central
                    Bank's through Frankfurter if that can't be reached), print {"ok": true} or {"error"}
"""
import json
import os
import sys
import time
import urllib.request

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "rates.json")


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "awl-converter"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.load(r)


def exchangerate_api():
    d = get("https://open.er-api.com/v6/latest/USD")
    if d.get("result") != "success":
        raise ValueError("no rates")
    return {"base": "USD", "time": d["time_last_update_unix"], "rates": d["rates"], "source": "ExchangeRate-API"}


def frankfurter():
    d = get("https://api.frankfurter.dev/v1/latest?base=USD")
    rates = dict(d["rates"], USD=1.0)
    when = time.mktime(time.strptime(d["date"] + " 16:00", "%Y-%m-%d %H:%M"))
    return {"base": "USD", "time": int(when), "rates": rates, "source": "European Central Bank"}


def main():
    problem = "The rates couldn't be fetched."
    for source in (exchangerate_api, frankfurter):
        try:
            got = source()
            if len(got["rates"]) < 10:
                continue
            os.makedirs(os.path.dirname(CACHE), exist_ok=True)
            got["fetched"] = int(time.time())
            with open(CACHE + ".part", "w") as f:
                json.dump(got, f)
            os.replace(CACHE + ".part", CACHE)
            print(json.dumps({"ok": True, "source": got["source"]}))
            return 0
        except Exception as e:  # offline, or the service changed
            problem = f"The rates couldn't be fetched ({type(e).__name__})."
    print(json.dumps({"error": problem}))
    return 1


if __name__ == "__main__":
    sys.exit(main())
