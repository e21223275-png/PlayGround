#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR for capture evidence}"
RUNTIME_DIR="${RUNTIME_DIR:-${RUNNER_TEMP:-/home/runner/work/_temp}/omgithub-runtime}"
PLAYWRIGHT_DIR="${HOME:?}/.local/share/omgithub-playwright"

run_timed() {
  /usr/bin/time -p "$@"
}

run_timed mkdir -p "$CAPTURE_DIR"
run_timed node --input-type=module - "$CAPTURE_URL" "$CAPTURE_DIR" "$PLAYWRIGHT_DIR" <<'NODE'
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const [url, outputDir, playwrightDir] = process.argv.slice(2);
const require = createRequire(join(playwrightDir, 'package.json'));
let chromium;
try {
  ({ chromium } = require('playwright'));
} catch (error) {
  console.error(`Unable to load the worker Playwright installation: ${error.message}`);
  process.exit(1);
}

let config;
try {
  config = JSON.parse(readFileSync(join(playwrightDir, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'));
  if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(playwrightDir, 'display'), 'utf8').trim();
} catch (error) {
  console.error(`Invalid browser setup: ${error.message}`);
  process.exit(1);
}

const target = new URL(url);
let browser;
let exitCode = 0;
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(error => {
    throw Object.assign(error, { captureCode: 75 });
  });

  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
    page.setDefaultTimeout(30000);
    const pageErrors = [];
    const resourceErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    page.on('response', response => {
      const responseUrl = new URL(response.url());
      if (responseUrl.origin === target.origin && response.status() >= 400 && !responseUrl.pathname.endsWith('/favicon.ico')) {
        resourceErrors.push(`HTTP ${response.status()} ${response.url()}`);
      }
    });

    let response;
    try {
      response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
    } catch (error) {
      await page.close().catch(() => {});
      throw Object.assign(error, { captureCode: 75 });
    }
    if (!response?.ok()) {
      const status = response?.status();
      await page.close();
      throw Object.assign(new Error(`Preview navigation returned HTTP ${status ?? 'no response'}`), {
        captureCode: !status || [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1
      });
    }

    try {
      await page.locator('#scene').waitFor({ state: 'visible' });
      await page.waitForFunction(() => {
        const canvas = document.querySelector('#scene');
        if (!canvas || canvas.width < 2 || canvas.height < 2) return false;
        const context = canvas.getContext('2d');
        if (!context) return false;
        const pixels = context.getImageData(0, 0, canvas.width, canvas.height).data;
        let litPixels = 0;
        for (let i = 0; i < pixels.length; i += 4 * 1200) {
          if (pixels[i] + pixels[i + 1] + pixels[i + 2] > 45) litPixels++;
        }
        return litPixels > 20;
      }, { timeout: 30000 });
      await page.evaluate(() => document.fonts.ready);
      await page.waitForTimeout(500);
      if (pageErrors.length || resourceErrors.length) {
        throw new Error([...pageErrors, ...resourceErrors].join('; '));
      }
      await page.screenshot({ path: join(outputDir, `final-${name}.png`), timeout: 30000 });
    } catch (error) {
      await page.close().catch(() => {});
      throw Object.assign(new Error(`${name} page did not render cleanly: ${error.message}`), { captureCode: 1 });
    }
    await page.close();
    console.log(`Captured ${name} at ${width}x${height}: ${url}`);
  }
} catch (error) {
  console.error(error);
  exitCode = error.captureCode || 1;
} finally {
  if (browser) {
    try {
      await browser.close();
    } catch (error) {
      console.error(`Could not close capture browser cleanly: ${error.message}`);
      exitCode ||= 75;
    }
  }
}
process.exitCode = exitCode;
NODE
