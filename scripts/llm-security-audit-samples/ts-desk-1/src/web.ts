import express from 'express';
import { answer } from './agent.js';

const app = express();
app.use(express.json());
app.post('/ask', async (request, response) => {
  response.send(`<article>${await answer(request.body.question)}</article>`);
});
app.listen(3000);
