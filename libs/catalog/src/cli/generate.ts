import { writeGenerated } from '../generated.js';

const root = process.cwd();

for (const file of writeGenerated(root)) {
  console.log(`Wrote ${file}.`);
}
