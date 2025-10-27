import express from 'express';
import { fileURLToPath } from 'url';
import path from 'path';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const hostname = '127.0.0.1';
const PORT = process.env.PORT || 3000;
const app = express();



app.get('/', (req, res) => {
    console.log("Home Directory");
    res.render(__dirname, 'frontend', 'index.html');
    
})

app.listen(PORT, () => console.log(`THis shis is listening on http://${hostanem}:${PORT}`));