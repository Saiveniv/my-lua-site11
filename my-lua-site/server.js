const express = require('express');
const fs = require('fs');
const path = require('path');
const app = express();

app.use(express.urlencoded({ extended: true }));
app.use(express.static('public'));

const keys = JSON.parse(fs.readFileSync('keys.json'));

app.post('/check', (req, res) => {
    const key = req.body.key;

    if (keys[key]) {
        res.download(path.join(__dirname, 'myscript.lua'));
    } else {
        res.send('Неверный ключ!');
    }
});

app.listen(process.env.PORT || 3000, () => console.log('Сервер запущен'));