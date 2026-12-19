"""Renders architecture.html to docs/images/architecture.png.
Run from the repo root:  pip install playwright && playwright install chromium
                         python docs/images/architecture/render.py
Icons are the official AWS, Kubernetes and project icons shipped with the `diagrams` package.
"""
import asyncio
from pathlib import Path

from playwright.async_api import async_playwright

HERE = Path(__file__).resolve().parent


async def main():
    async with async_playwright() as p:
        browser = await p.chromium.launch()
        page = await browser.new_page(viewport={"width": 2400, "height": 1830})
        await page.goto((HERE / "architecture.html").as_uri())
        await page.wait_for_timeout(1500)  # icons load and the arrows are drawn
        await page.locator("#canvas").screenshot(path=str(HERE.parent / "architecture.png"))
        await browser.close()


asyncio.run(main())
