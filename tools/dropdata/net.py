"""Small HTTP helper on the standard library: conditional GETs, retries, Retry-After."""

import json
import time
import urllib.error
import urllib.request

USER_AGENT = "dropdata/1.0 (personal WoW addon data tool)"
MAX_WAIT = 900  # never sleep longer than this on a Retry-After


class NotModified(Exception):
	"""The server answered 304: the cached copy is still current."""


def Get(url, headers=None, retries=4, timeout=60):
	"""Return (status, headers, body bytes). Raises NotModified on 304."""
	allHeaders = {"User-Agent": USER_AGENT, "Accept-Encoding": "identity"}
	allHeaders.update(headers or {})
	delay = 5
	for attempt in range(retries + 1):
		req = urllib.request.Request(url, headers=allHeaders)
		try:
			with urllib.request.urlopen(req, timeout=timeout) as resp:
				return resp.status, resp.headers, resp.read()
		except urllib.error.HTTPError as err:
			if err.code == 304:
				raise NotModified() from None
			retryable = err.code == 429 or err.code >= 500
			if not retryable or attempt == retries:
				body = err.read()[:300].decode("utf-8", "replace")
				raise RuntimeError(f"HTTP {err.code} for {url}: {body}") from None
			wait = err.headers.get("Retry-After")
			wait = int(wait) if wait and wait.isdigit() else delay
			wait = min(wait, MAX_WAIT)
			print(f"  HTTP {err.code}, waiting {wait}s before retrying")
			time.sleep(wait)
			delay *= 2
		except (urllib.error.URLError, TimeoutError) as err:
			if attempt == retries:
				raise
			print(f"  network error ({err}), retrying in {delay}s")
			time.sleep(delay)
			delay *= 2
	raise RuntimeError("unreachable")


def GetJson(url, headers=None):
	_, respHeaders, body = Get(url, headers)
	return respHeaders, json.loads(body)
