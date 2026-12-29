// stdin: Discogs releases XML -> argv[1]: SQLite track lists of the vinyl and CD releases,
// one zlib blob per release: "position\tduration\ttitle\n"...
#include <expat.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
static char cd[8192]; static int cn; static char path[32][16]; static int depth, keep; static long long id;
static char pos[256],dur[64],tit[8192]; static char*out; static size_t on,oc; static sqlite3*db; static sqlite3_stmt*ins; static long long n,raw,packed;
static void put(const char*s){ size_t l=strlen(s); if(on+l+2>oc){oc=(on+l+2)*2;out=realloc(out,oc);} for(size_t i=0;i<l;i++) out[on++]=(s[i]=='\t'||s[i]=='\n'||s[i]=='\r')?' ':s[i]; }
static const char*attr(const char**a,const char*k){ for(;*a;a+=2) if(!strcmp(*a,k)) return a[1]; return ""; }
static void start(void*u,const char*e,const char**a){ if(depth<32){strncpy(path[depth],e,15);path[depth][15]=0;} depth++; cn=0;cd[0]=0;
  if(depth==2){id=atoll(attr(a,"id"));keep=0;on=0;}
  else if(depth==4&&!strcmp(path[2],"formats")){const char*f=attr(a,"name"); if(!strcmp(f,"Vinyl")||!strcmp(f,"Flexi-disc")||!strcmp(f,"Lathe Cut")||!strcmp(f,"Shellac")||!strncmp(f,"CD",2)||!strcmp(f,"SACD")||!strcmp(f,"Hybrid"))keep=1;}
  else if(depth==4&&!strcmp(path[2],"tracklist")){pos[0]=dur[0]=tit[0]=0;} }
static void end(void*u,const char*e){
  if(depth==5&&!strcmp(path[2],"tracklist")){ if(!strcmp(e,"position"))snprintf(pos,sizeof pos,"%s",cd); else if(!strcmp(e,"duration"))snprintf(dur,sizeof dur,"%s",cd); else if(!strcmp(e,"title"))snprintf(tit,sizeof tit,"%s",cd); }
  else if(depth==4&&!strcmp(path[2],"tracklist")&&!strcmp(e,"track")){ if((pos[0]||dur[0])&&tit[0]){put(pos);out[on++]='\t';put(dur);out[on++]='\t';put(tit);out[on++]='\n';} }
  else if(depth==2&&keep&&on){ static unsigned char z[1<<22]; uLongf zl=sizeof z; if(compress2(z,&zl,(unsigned char*)out,on,6)==Z_OK){ sqlite3_bind_int64(ins,1,id);sqlite3_bind_blob(ins,2,z,(int)zl,SQLITE_STATIC); if(sqlite3_step(ins)!=SQLITE_DONE){fprintf(stderr,"%s\n",sqlite3_errmsg(db));exit(1);} sqlite3_reset(ins); n++;raw+=on;packed+=zl; } }
  depth--; cn=0;cd[0]=0; }
static void chars(void*u,const char*s,int l){ if(cn+l>=(int)sizeof cd)l=sizeof cd-1-cn; memcpy(cd+cn,s,l);cn+=l;cd[cn]=0; }
int main(int c,char**v){ if(sqlite3_open(v[1],&db))return 1; oc=1<<20;out=malloc(oc);
  sqlite3_exec(db,"PRAGMA journal_mode=OFF;PRAGMA synchronous=OFF;CREATE TABLE track(release INTEGER PRIMARY KEY,data BLOB);BEGIN;",0,0,0);
  if(sqlite3_prepare_v2(db,"INSERT INTO track VALUES(?,?)",-1,&ins,0))return 1;
  XML_Parser P=XML_ParserCreate("UTF-8");XML_SetElementHandler(P,start,end);XML_SetCharacterDataHandler(P,chars);
  static char b[1<<20];size_t l;int bad=0; while((l=fread(b,1,sizeof b,stdin))>0) if(!XML_Parse(P,b,(int)l,0)){fprintf(stderr,"XML: %s\n",XML_ErrorString(XML_GetErrorCode(P)));bad=1;break;}
  if(!bad&&!XML_Parse(P,"",0,1)){fprintf(stderr,"fin: %s\n",XML_ErrorString(XML_GetErrorCode(P)));bad=2;}
  if(sqlite3_exec(db,"COMMIT",0,0,0)){fprintf(stderr,"%s\n",sqlite3_errmsg(db));bad=3;} printf("%lld listes, %.2f Go, %.2f Go compresse\n",n,raw/1e9,packed/1e9); sqlite3_close(db); return bad; }
