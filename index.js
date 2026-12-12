const http = require('node:http');
const WebSocket = require('ws');
let active = false;
let last = 0;
http.createServer((req,res) => {
  const reply = (code, body) => { res.writeHead(code, {'Content-Type':'text/plain; charset=utf-8','Cache-Control':'no-store'}); res.end(body); };
  if(req.method !== 'GET') return reply(405,'Method not allowed');
  if(req.url === '/health' || req.url === '/') return reply(200,'HTTPS bridge online');
  if(req.url !== '/probe') return reply(404,'Not found');
  if(active || Date.now()-last < 5000) return reply(429,'Повторите через несколько секунд');
  active = true; last = Date.now();
  let done = false, socket, timer;
  function finish(code, message) {
    if(done) return; done = true; active = false; clearTimeout(timer);
    if(socket) socket.terminate();
    reply(code,message);
  }
  try {
    socket = new WebSocket('wss://ws-api.oneme.ru/websocket',{origin:'https://web.max.ru',handshakeTimeout:12000});
    timer = setTimeout(()=>finish(504,'MAX: нет ответа'),15000);
    socket.on('open',()=>socket.ping());
    socket.on('pong',()=>finish(200,'MAX: WebSocket отвечает. Авторизации пока нет.'));
    socket.on('error',()=>finish(502,'MAX: ошибка подключения сервера'));
    socket.on('close',()=>finish(502,'MAX: соединение закрыто'));
  } catch { finish(502,'MAX: ошибка подключения'); }
}).listen(process.env.PORT || 10000,'0.0.0.0');
