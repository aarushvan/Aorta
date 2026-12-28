import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { posix } from 'node:path';

// Use tracked names so Windows also catches case mismatches and uncommitted assets.
const tracked = new Set(execFileSync('git', ['ls-files', '-z'], {encoding:'utf8', maxBuffer: 8000000}).split('\0'));
for (const name of [...tracked]) {
  for (let dir = posix.dirname(name); dir !== '.'; dir = posix.dirname(dir)) tracked.add(dir);
}
for (const file of ['README.md', 'CONTRIBUTING.md', 'docs/USER-GUIDE.md']) {
  const source = readFileSync(file, 'utf8').replace(/^```[^]*?^```/gm, '');
  for (const [, href] of source.matchAll(/(?:\]\(|(?:href|src)=")([^"\s)]+)/g)) {
    if (/^(?:[a-z]+:|#)/i.test(href)) continue;
    const target = decodeURIComponent(href.split(/[?#]/)[0]);
    const path = posix.join(posix.dirname(file), target).replace(/\/$/, '');
    if (!tracked.has(path)) {
      console.error(file + ' references an untracked path: ' + href);
      process.exitCode = 1;
    }
  }
}
