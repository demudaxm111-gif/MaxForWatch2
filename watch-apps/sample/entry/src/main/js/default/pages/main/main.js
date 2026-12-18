import bridge from '../../common/bridge.js';
var serial = 0;
var timer = 0;
var cache = {};
var groups = ['абвг','деёж','зийк','лмно','прст','уфхц','чшщъ','ыьэю','я.,?'];
var wins = ['012','345','678','036','147','258','048','246'];
function uuid(){
    var s = '';
    for(var i=0;i<36;i++){
        s += i===8||i===13||i===18||i===23 ? '-' : i===14 ? '4' : i===19 ? 'a' : '0123456789abcdef'.charAt(Math.floor(Math.random()*16));
    }
    return s;
}
export default {
    data:{
        screen:'home', note:'', id:'', title:'MAX', p:0, more:false, busy:false, items:[], lines:[],
        draft:'', op:'', letters:'', keys:groups, cells:['','','','','','','','',''],
        turn:'X', result:'Ход X', end:false, x:0,o:0, starter:'X'
    },
    onInit(){
        var self=this;
        bridge.listen(function(m){
            if(m.t!=='gt'||m.n!==serial||!self.busy)return;
            clearTimeout(timer);
            self.busy=false;
            if(m.error){self.note=m.error;return;}
            if(m.sent){self.draft='';self.op='';self.screen='read';self.load(0);return;}
            if(!m.items&&!m.lines)return;
            cache[self.id+'_'+self.p]=m;
            self.show(m);
        });
    },
    onDestroy(){clearTimeout(timer);serial++;bridge.listen(null);cache={};},
    show(m){
        this.items=m.items||[];
        this.lines=m.lines||[];
        this.more=m.more;
        this.note=this.items.length||this.lines.length?'':'Пусто';
    },
    request(t){
        var self=this,n=++serial;
        clearTimeout(timer);
        this.busy=true;
        this.note=t==='send'?'Отправка…':'Обновление…';
        function failed(){
            if(n!==serial||!self.busy)return;
            self.busy=false;
            self.note=t==='send'?'Проверь отправку в MAX':'Нет связи • iPhone';
        }
        timer=setTimeout(failed,26000);
        bridge.send({t:t,n:n,id:this.id,p:this.p,body:t==='send'?this.draft:'',op:this.op},function(ok){if(!ok)failed();});
    },
    load(p){
        this.p=p;
        this.show(cache[this.id+'_'+p]||{});
        this.request(this.screen);
    },
    list(){
        this.id='';this.title='MAX';this.screen='list';this.draft='';this.op='';
        bridge.start(function(){});
        this.load(0);
    },
    home(){clearTimeout(timer);serial++;this.busy=false;this.screen='home';},
    openChat(i){
        var a=this.items[i];
        if(!a)return;
        this.id=a.id;this.title=a.title;this.screen='read';this.load(0);
    },
    prev(){if(this.p>0)this.load(this.p-1);},
    next(){if(this.more)this.load(this.p+1);},
    refresh(){this.load(0);},
    compose(){
        serial++;clearTimeout(timer);this.busy=false;
        this.screen='type';this.letters='';this.note='';
    },
    cancel(){if(!this.busy){this.screen='read';this.load(0);}},
    key(i){if(!this.busy)this.letters=groups[i];},
    add(c){
        if(!this.busy&&this.draft.length<140){this.draft+=c;this.op='';this.note='';}
        this.letters='';
    },
    space(){this.add(' ');},
    erase(){
        if(this.letters){this.letters='';return;}
        if(!this.busy){this.draft=this.draft.slice(0,-1);this.op='';this.note='';}
    },
    send(){
        if(this.busy||!this.draft.trim())return;
        if(!this.op)this.op=uuid();
        this.request('send');
    },
    game(){this.screen='game';},
    reset(){
        if(this.end)this.starter=this.starter==='X'?'O':'X';
        this.turn=this.starter;this.end=false;this.result='Ход '+this.turn;
        this.cells=['','','','','','','','',''];
    },
    play(i){
        if(this.end||this.cells[i])return;
        var a=this.cells.slice(0);
        a[i]=this.turn;this.cells=a;
        for(var j=0;j<wins.length;j++){
            var w=wins[j];
            if(a[w[0]]&&a[w[0]]===a[w[1]]&&a[w[1]]===a[w[2]]){
                this.end=true;this.result='Победа '+this.turn;
                if(this.turn==='X')this.x++;else this.o++;
                return;
            }
        }
        if(a.indexOf('')<0){this.end=true;this.result='Ничья';return;}
        this.turn=this.turn==='X'?'O':'X';this.result='Ход '+this.turn;
    },
    move0(){this.play(0);}, group0(){this.key(0);}, char0(){this.add(this.letters[0]);}, chat0(){this.openChat(0);},
    move1(){this.play(1);}, group1(){this.key(1);}, char1(){this.add(this.letters[1]);}, chat1(){this.openChat(1);},
    move2(){this.play(2);}, group2(){this.key(2);}, char2(){this.add(this.letters[2]);}, chat2(){this.openChat(2);},
    move3(){this.play(3);}, group3(){this.key(3);}, char3(){this.add(this.letters[3]);},
    move4(){this.play(4);}, group4(){this.key(4);},
    move5(){this.play(5);}, group5(){this.key(5);},
    move6(){this.play(6);}, group6(){this.key(6);},
    move7(){this.play(7);}, group7(){this.key(7);},
    move8(){this.play(8);}, group8(){this.key(8);},
    back(){if(this.screen==='read')this.list();else this.home();}
};
