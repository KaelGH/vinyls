// stdin: Discogs releases XML -> argv[1]: SQLite catalogue (vinyl and CD releases)
#include <expat.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#define CAP 4096
typedef struct { char s[CAP]; int n; } Str;
static void add(Str*b,const char*t,int n){ if(b->n+n>=CAP) n=CAP-1-b->n; if(n>0){memcpy(b->s+b->n,t,n);b->n+=n;} b->s[b->n]=0; }
static void adds(Str*b,const char*t){ add(b,t,(int)strlen(t)); }
static void clr(Str*b){ b->n=0;b->s[0]=0; }
static sqlite3*db; static sqlite3_stmt*ins,*insb;
static char path[32][24]; static int depth; static XML_Parser P;
static Str cdata,artist,name,anv,join,title,label,catno,fmtText,descr,country,released; static long long id,master,total,kept,withBar,trackBytes,tracks,other;
static int vinyl,cd,discsV,discsC,box; static long long bars[64]; static int nb; static int curKeep;
static const char*attr(const char**a,const char*k){ for(;*a;a+=2) if(!strcmp(*a,k)) return a[1]; return ""; }
static int at(int d,const char*n){ return depth>d && !strcmp(path[d],n); }
static void addUnique(Str*b,const char*t){ if(!*t||!strcmp(t,"none")) return; if(b->n && strstr(b->s,t)) return; if(b->n) adds(b,", "); adds(b,t); }
static void start(void*u,const char*n,const char**a){
  if(depth<32){ strncpy(path[depth],n,23); path[depth][23]=0; } depth++; clr(&cdata);
  if(depth==2){ id=atoll(attr(a,"id")); master=0; clr(&artist);clr(&title);clr(&label);clr(&catno);clr(&fmtText);clr(&descr);clr(&country);clr(&released);clr(&join); vinyl=cd=discsV=discsC=box=nb=0; }
  else if(depth==4 && at(2,"artists")){ clr(&name);clr(&anv); }
  else if(depth==4 && at(2,"labels")){ if(!label.n) adds(&label,attr(a,"name")); addUnique(&catno,attr(a,"catno")); }
  else if(depth==4 && at(2,"formats")){ const char*f=attr(a,"name"); int q=atoi(attr(a,"qty")); if(q<1)q=1; if(q>99)q=99; curKeep=0;
    if(!strcmp(f,"Vinyl")||!strcmp(f,"Flexi-disc")||!strcmp(f,"Lathe Cut")||!strcmp(f,"Shellac")){vinyl=1;discsV+=q;curKeep=1;}
    else if(!strncmp(f,"CD",2)||!strcmp(f,"SACD")||!strcmp(f,"Hybrid")){cd=1;discsC+=q;curKeep=1;}
    if(curKeep) addUnique(&fmtText,attr(a,"text")); }
  else if(depth==4 && at(2,"identifiers") && !strcmp(attr(a,"type"),"Barcode")){ const char*v=attr(a,"value"); long long c=0;int k=0; for(;*v;v++) if(isdigit((unsigned char)*v)){ if(k<18)c=c*10+(*v-'0'); k++; }
    if((k==8||k==12||k==13||k==14)&&c>0){ int dup=0; for(int i=0;i<nb;i++) if(bars[i]==c)dup=1; if(!dup&&nb<64)bars[nb++]=c; } }
}
static void finish(void){
  total++; if(!vinyl&&!cd){other++;return;} kept++; if(nb)withBar++;
  int y=atoi(released.s); sqlite3_bind_int64(ins,1,id); if(master)sqlite3_bind_int64(ins,2,master); else sqlite3_bind_null(ins,2);
  Str*t[]={&artist,&title}; for(int i=0;i<2;i++) sqlite3_bind_text(ins,3+i,t[i]->s,t[i]->n,SQLITE_STATIC);
  if(y>1000)sqlite3_bind_int(ins,5,y); else sqlite3_bind_null(ins,5);
  Str*r[]={&country,&label,&catno}; for(int i=0;i<3;i++) sqlite3_bind_text(ins,6+i,r[i]->s,r[i]->n,SQLITE_STATIC);
  sqlite3_bind_int(ins,9,vinyl|(cd<<1)); sqlite3_bind_int(ins,10,vinyl?discsV:discsC);
  sqlite3_bind_text(ins,11,descr.s,descr.n,SQLITE_STATIC); sqlite3_bind_text(ins,12,fmtText.s,fmtText.n,SQLITE_STATIC);
  if(sqlite3_step(ins)!=SQLITE_DONE){fprintf(stderr,"%s\n",sqlite3_errmsg(db));exit(1);} sqlite3_reset(ins);
  for(int i=0;i<nb;i++){ sqlite3_bind_int64(insb,1,bars[i]);sqlite3_bind_int64(insb,2,id);if(sqlite3_step(insb)!=SQLITE_DONE){fprintf(stderr,"%s\n",sqlite3_errmsg(db));exit(1);} sqlite3_reset(insb);} 
}
static void end(void*u,const char*n){
  if(depth==3){ if(!strcmp(n,"title"))title=cdata; else if(!strcmp(n,"country"))country=cdata; else if(!strcmp(n,"released"))released=cdata; else if(!strcmp(n,"master_id"))master=atoll(cdata.s); }
  else if(depth==5 && at(2,"artists")){ if(!strcmp(n,"name"))name=cdata; else if(!strcmp(n,"anv"))anv=cdata; else if(!strcmp(n,"join"))join=cdata; }
  else if(depth==4 && at(2,"artists")){ Str*x=anv.n?&anv:&name; int l=x->n; // drop the " (2)" that tells homonyms apart
    if(l>3&&x->s[l-1]==')'){int i=l-2;while(i>0&&isdigit((unsigned char)x->s[i]))i--; if(i<l-2&&i>0&&x->s[i]=='('&&x->s[i-1]==' ')l=i-1;}
    add(&artist,x->s,l); if(join.n){ if(strcmp(join.s,","))adds(&artist," "); adds(&artist,join.s); adds(&artist," "); } clr(&join); }
  else if(depth==6 && at(2,"formats") && curKeep && !strcmp(n,"description")) addUnique(&descr,cdata.s);
  else if(at(2,"tracklist") && (!strcmp(n,"title")||!strcmp(n,"duration")||!strcmp(n,"position"))){trackBytes+=cdata.n+1; if(!strcmp(n,"title"))tracks++;}
  if(depth==2){ while(artist.n&&artist.s[artist.n-1]==' ')artist.s[--artist.n]=0; finish(); if(total%1000000==0)fprintf(stderr,"%lldM lus, %lld gardes\n",total/1000000,kept);} 
  clr(&cdata); depth--;
}
static void chars(void*u,const char*s,int n){ add(&cdata,s,n); }
int main(int c,char**v){
  if(sqlite3_open(v[1],&db))return 1;
  sqlite3_exec(db,"PRAGMA journal_mode=OFF;PRAGMA synchronous=OFF;PRAGMA cache_size=-400000;"
   "CREATE TABLE release(id INTEGER PRIMARY KEY,master INT,artist TEXT,title TEXT,year INT,country TEXT,label TEXT,catno TEXT,format INT,discs INT,descr TEXT,color TEXT);"
   "CREATE TABLE bar(code INT,release INT);BEGIN;",0,0,0);
  if(sqlite3_prepare_v2(db,"INSERT INTO release VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",-1,&ins,0)||sqlite3_prepare_v2(db,"INSERT INTO bar VALUES(?,?)",-1,&insb,0)){fprintf(stderr,"%s\n",sqlite3_errmsg(db));return 1;}
  P=XML_ParserCreate("UTF-8"); XML_SetElementHandler(P,start,end); XML_SetCharacterDataHandler(P,chars);
  static char buf[1<<20]; size_t n; long long bytes=0; int bad=0;
  while((n=fread(buf,1,sizeof buf,stdin))>0){ bytes+=n; if(!XML_Parse(P,buf,(int)n,0)){fprintf(stderr,"XML ligne %lu: %s\n",XML_GetCurrentLineNumber(P),XML_ErrorString(XML_GetErrorCode(P)));bad=1;break;} }
  if(!bad&&!XML_Parse(P,"",0,1)){fprintf(stderr,"fin de fichier: %s\n",XML_ErrorString(XML_GetErrorCode(P)));bad=2;}
  if(sqlite3_exec(db,"COMMIT;",0,0,0)){fprintf(stderr,"%s\n",sqlite3_errmsg(db));bad=3;}
  printf("lus %lld | vinyle/CD %lld | autres %lld | avec code-barres %lld | XML %.1f Go | pistes %lld (%.2f Go)\n",total,kept,other,withBar,bytes/1e9,tracks,trackBytes/1e9);
  sqlite3_close(db); return bad;
}
