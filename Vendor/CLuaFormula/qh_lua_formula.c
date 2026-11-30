#include "qh_lua_formula.h"
#include "lua.h"
#include "lauxlib.h"
#include "ta_common.h"
#include "ta_func.h"
#include "qihui_talib_bridge.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MEMORY_CAP (32u*1024u*1024u)
#define HOOK_COUNT 1000
#define HOOK_LIMIT 3000
typedef struct {
    size_t allocated;
    size_t variance_work;
    int hooks, calls, count, used, capacity;
    const double *bars;
    QHLuaPlot *plots;
    double *values;
    const char *source;
    size_t source_size;
} Context;

static void *limited_alloc(void *ud, void *p,size_t old,size_t n) {
    Context *c=ud;
    if(!p) old=0;
    if(!n){free(p);c->allocated-=old;return NULL;}
    if(n>old && n-old>MEMORY_CAP-c->allocated) return NULL;
    void *q=realloc(p,n);
    if(q) c->allocated=c->allocated-old+n;
    return q;
}
static Context *context(lua_State *L) {
    return *(Context**)lua_getextraspace(L);
}
static void limit_hook(lua_State *L,lua_Debug *ar) {
    (void)ar;
    if(++context(L)->hooks>HOOK_LIMIT) luaL_error(L,"instruction limit");
}
static double number_or_nan(lua_State *L,int index) {
    if(lua_type(L,index)!=LUA_TNUMBER) return NAN;
    double x=lua_tonumber(L,index);
    return isfinite(x)?x:NAN;
}
static void push_value(lua_State *L,double value) {
    if(isfinite(value)) lua_pushnumber(L,value);
    else lua_pushboolean(L,0);
}
static double sample(lua_State *L,int arg,int i);
static void new_series(lua_State *L,int count){
    lua_createtable(L,count,0);
    luaL_setmetatable(L,"qh.series");
}
static int series_operation(lua_State *L){
    Context *c=context(L);
    if(++c->calls>128)return luaL_error(L,"indicator call limit");
    int op=(int)lua_tointeger(L,lua_upvalueindex(1));
    new_series(L,c->count);int table=lua_gettop(L);
    for(int i=1;i<=c->count;i++){
        double a=sample(L,1,i),b=op==5?0:sample(L,2,i),v=NAN;
        if(isfinite(a)&&isfinite(b))switch(op){
            case 0:v=a+b;break;case 1:v=a-b;break;case 2:v=a*b;break;
            case 3:if(b!=0)v=a/b;break;case 4:v=pow(a,b);break;case 5:v=-a;break;
        }
        push_value(L,v);lua_rawseti(L,table,i);
    }
    return 1;
}
static int as_series(lua_State *L){
    Context *c=context(L);
    if(lua_istable(L,1)){lua_settop(L,1);return 1;}
    if(lua_type(L,1)!=LUA_TNUMBER)return luaL_error(L,"expected numeric series");
    double x=number_or_nan(L,1);
    new_series(L,c->count);int table=lua_gettop(L);
    for(int i=1;i<=c->count;i++){push_value(L,x);lua_rawseti(L,table,i);}
    return 1;
}
static int plot(lua_State *L) {
    Context *c=context(L);
    if(c->used>=c->capacity) return luaL_error(L,"too many plots");
    size_t len=0,clen=0;
    if(lua_type(L,1)!=LUA_TSTRING || lua_type(L,3)!=LUA_TSTRING)
        return luaL_error(L,"plot name/color must be strings");
    const char *name=lua_tolstring(L,1,&len),*color=lua_tolstring(L,3,&clen);
    luaL_checktype(L,2,LUA_TTABLE);
    double width=luaL_checknumber(L,4);
    int style=0;
    if(!lua_isnoneornil(L,5)){
        const char *s=luaL_checkstring(L,5);
        if(!strcmp(s,"solid"))style=0;
        else if(!strcmp(s,"dash"))style=1;
        else if(!strcmp(s,"dot"))style=2;
        else if(!strcmp(s,"histogram"))style=3;
        else return luaL_error(L,"invalid plot style");
    }
    if(len==0 || len>=sizeof(c->plots[0].name) || strlen(name)!=len ||
       clen==0 || clen>=sizeof(c->plots[0].color) || strlen(color)!=clen ||
       !isfinite(width) || width<1 || width>5) return luaL_error(L,"invalid plot metadata");
    for(int j=0;j<c->used;j++) if(!strcmp(c->plots[j].name,name)) return luaL_error(L,"duplicate plot");
    QHLuaPlot *p=&c->plots[c->used];
    memcpy(p->name,name,len+1);memcpy(p->color,color,clen+1);p->width=width;p->style=style;
    for(int i=0;i<c->count;i++){
        lua_rawgeti(L,2,i+1);
        if(lua_type(L,-1)!=LUA_TNUMBER && !lua_isnil(L,-1) && !(lua_isboolean(L,-1)&&!lua_toboolean(L,-1)))
            return luaL_error(L,"plot values must be finite numbers or missing");
        c->values[(size_t)c->used*c->count+i]=number_or_nan(L,-1);
        lua_pop(L,1);
    }
    c->used++;
    return 0;
}
typedef TA_RetCode (*Kernel)(int,int,const double*,int,int*,int*,double*);
static int indicator(lua_State *L) {
    Context *c=context(L);
    if(++c->calls>128) return luaL_error(L,"indicator call limit");
    luaL_checktype(L,1,LUA_TTABLE);
    lua_Integer period=luaL_checkinteger(L,2);
    if(period<1 || period>QH_LUA_MAX_BARS) return luaL_error(L,"invalid period");
    int selector=(int)lua_tointeger(L,lua_upvalueindex(1));
    Kernel kernels[]={TA_SMA,TA_EMA,TA_WMA,TA_MAX,TA_MIN,TA_SUM};
    if(selector<0 || selector>=6) return luaL_error(L,"invalid indicator");
    /* Lua-managed scratch survives a Lua allocation error without C leaks. */
    double *input=lua_newuserdatauv(L,(size_t)(c->count?c->count:1)*sizeof(double),0);
    double *output=lua_newuserdatauv(L,(size_t)(c->count?c->count:1)*sizeof(double),0);
    for(int i=0;i<c->count;i++){
        lua_rawgeti(L,1,i+1);input[i]=number_or_nan(L,-1);lua_pop(L,1);
    }
    new_series(L,c->count);
    int table=lua_gettop(L);
    for(int i=0;i<c->count;i++){lua_pushboolean(L,0);lua_rawseti(L,table,i+1);}
    for(int start=0;start<c->count;){
        if(!isfinite(input[start])){start++;continue;}
        int end=start+1;while(end<c->count&&isfinite(input[end]))end++;
        if(period==1){
            for(int i=start;i<end;i++){push_value(L,input[i]);lua_rawseti(L,table,i+1);}
        }else if(end-start>=period){
            int begin=0,n=0;
            TA_RetCode rc=kernels[selector](0,end-start-1,input+start,(int)period,&begin,&n,output);
            if(rc!=TA_SUCCESS || begin<0 || n<0 || begin+n>end-start) return luaL_error(L,"TA-Lib calculation failed");
            for(int i=0;i<n;i++){push_value(L,output[i]);lua_rawseti(L,table,start+begin+i+1);}
        }
        start=end;
    }
    return 1;
}
/* Explicit-alpha SMA and Wilder use their own defined seed. Standard EMA,
   DEMA and TEMA use TA-Lib EMA warm-up; every gap resets. */
static int smooth_series(const double *x,int count,int seed_period,double alpha,
                         double *y,double *scratch,double *out) {
    for(int i=0;i<count;i++)y[i]=NAN;
    for(int start=0;start<count;){
        if(!isfinite(x[start])){start++;continue;}
        int end=start+1;while(end<count&&isfinite(x[end]))end++;
        if(end-start>=seed_period){
            int seed=start+seed_period-1,begin=0,n=0;
            double value=x[start];
            if(seed_period>1){
                if(TA_SMA(0,seed_period-1,x+start,seed_period,&begin,&n,&value)!=TA_SUCCESS||n!=1)return 0;
            }
            scratch[0]=scratch[1]=value;
            for(int i=seed+1;i<end;i++)scratch[i-seed+1]=x[i];
            if(QH_EMA_ALPHA(scratch,end-seed+1,alpha,&begin,&n,out)!=TA_SUCCESS||begin!=1||n!=end-seed)return 0;
            for(int i=0;i<n;i++)y[seed+i]=out[i];
            y[seed]=value;
        }
        start=end;
    }
    return 1;
}
static int filtered_series(const double *x,int count,int p,double *y,double *out,Kernel kernel) {
    for(int i=0;i<count;i++)y[i]=NAN;
    for(int start=0;start<count;){
        if(!isfinite(x[start])){start++;continue;}
        int end=start+1;while(end<count&&isfinite(x[end]))end++;
        if(p==1){for(int i=start;i<end;i++)y[i]=x[i];}
        else if(end-start>=p){
            int begin=0,n=0;
            if(kernel(0,end-start-1,x+start,p,&begin,&n,out)!=TA_SUCCESS||
               begin<0||n<0||begin+n>end-start)return 0;
            for(int i=0;i<n;i++)y[start+begin+i]=out[i];
        }
        start=end;
    }
    return 1;
}
static int extended_indicator(lua_State *L){
    Context *c=context(L);
    if(++c->calls>128)return luaL_error(L,"indicator call limit");
    luaL_checktype(L,1,LUA_TTABLE);
    lua_Integer raw=luaL_checkinteger(L,2);
    if(raw<1||raw>QH_LUA_MAX_BARS)return luaL_error(L,"invalid period");
    int p=(int)raw,n=c->count,sel=(int)lua_tointeger(L,lua_upvalueindex(1));
    double alpha=2.0/(p+1);
    if(sel==1){
        lua_Integer m=luaL_checkinteger(L,3);
        if(m<1||m>p)return luaL_error(L,"invalid SMA weight");
        alpha=(double)m/p;
    }
    if(sel==2)alpha=1.0/p;
    /* Bounded scratch, owned by the Lua VM even on allocation failure. */
    size_t stride=(size_t)n+2;
    double *buf=lua_newuserdatauv(L,6*stride*sizeof(double),0);
    double *x=buf,*a=x+stride,*b=a+stride,*d=b+stride,*scratch=d+stride,*out=scratch+stride;
    for(int i=0;i<n;i++){lua_rawgeti(L,1,i+1);x[i]=number_or_nan(L,-1);lua_pop(L,1);}
    int ok=1;
    if(sel==1||sel==2){
        ok=smooth_series(x,n,sel==2?p:1,alpha,a,scratch,out);
    }else if(sel==3){
        int half=p/2>0?p/2:1,root=(int)sqrt((double)p);
        ok=filtered_series(x,n,half,a,out,TA_WMA)&&filtered_series(x,n,p,b,out,TA_WMA);
        for(int i=0;i<n;i++)d[i]=2*a[i]-b[i];
        if(ok)ok=filtered_series(d,n,root,a,out,TA_WMA);
    }else if(sel==4||sel==5){
        ok=filtered_series(x,n,p,a,out,TA_EMA)&&filtered_series(a,n,p,b,out,TA_EMA);
        if(ok&&sel==5)ok=filtered_series(b,n,p,d,out,TA_EMA);
        if(ok)for(int i=0;i<n;i++)a[i]=sel==4?2*a[i]-b[i]:3*a[i]-3*b[i]+d[i];
    }else if(sel==6){
        /* Centered population variance uses the existing TA-Lib adapter.
           Bound its O(window * count) work across the entire VM invocation. */
        for(int i=0;i<n;i++)a[i]=NAN;
        for(int start=0;start<n;){
            if(!isfinite(x[start])){start++;continue;}
            int end=start+1;while(end<n&&isfinite(x[end]))end++;
            if(p==1){for(int i=start;i<end;i++)a[i]=0;}
            else if(end-start>=p){
                size_t work=(size_t)p*(end-start-p+1);
                if(work>30000000u-c->variance_work)return luaL_error(L,"STD work limit");
                c->variance_work+=work;
                int begin=0,k=0;
                if(QH_CENTERED_VAR(x+start,end-start,p,&begin,&k,out)!=TA_SUCCESS||
                   begin<0||k<0||begin+k>end-start){ok=0;break;}
                for(int i=0;i<k;i++)a[start+begin+i]=sqrt(out[i]);
            }
            start=end;
        }
    }else ok=0;
    if(!ok)return luaL_error(L,"extended TA-Lib calculation failed");
    new_series(L,n);
    int table=lua_gettop(L);
    for(int i=0;i<n;i++){push_value(L,a[i]);lua_rawseti(L,table,i+1);}
    return 1;
}
/* Constant or series arguments are explicit; false/nil denotes a missing sample. */
static double sample(lua_State *L,int arg,int i) {
    if(lua_istable(L,arg)){
        lua_rawgeti(L,arg,i);double x=number_or_nan(L,-1);lua_pop(L,1);return x;
    }
    return number_or_nan(L,arg);
}
static int pointwise(lua_State *L) {
    Context *c=context(L);
    if(++c->calls>128)return luaL_error(L,"indicator call limit");
    luaL_checktype(L,1,LUA_TTABLE);
    int selector=(int)lua_tointeger(L,lua_upvalueindex(1));
    if(selector==1 && !lua_istable(L,2)){
        lua_Integer p=luaL_checkinteger(L,2);
        if(p<0||p>QH_LUA_MAX_BARS)return luaL_error(L,"invalid REF offset");
    }
    if(selector==2 && !lua_istable(L,2))luaL_checknumber(L,2);
    new_series(L,c->count);
    int table=lua_gettop(L);double previous=NAN;
    for(int i=1;i<=c->count;i++){
        double x=sample(L,1,i),out=NAN;
        if(selector==0)out=fabs(x);
        else if(selector==1){
            double p=sample(L,2,i);
            if(isfinite(p)&&p>=0&&p<i&&floor(p)==p)out=sample(L,1,i-(int)p);
        }else if(selector==2){
            double a=sample(L,2,i);
            if(isfinite(x)&&isfinite(a)&&a>=0&&a<=1)
                out=isfinite(previous)?previous+a*(x-previous):x;
            previous=out;
        }
        push_value(L,out);lua_rawseti(L,table,i);
    }
    return 1;
}
static int cross(lua_State *L) {
    Context *c=context(L);
    if(++c->calls>128)return luaL_error(L,"indicator call limit");
    luaL_checktype(L,1,LUA_TTABLE);luaL_checktype(L,2,LUA_TTABLE);
    new_series(L,c->count);
    int table=lua_gettop(L);
    double a=NAN,b=NAN;
    for(int i=1;i<=c->count;i++){
        lua_rawgeti(L,1,i);double x=number_or_nan(L,-1);lua_pop(L,1);
        lua_rawgeti(L,2,i);double y=number_or_nan(L,-1);lua_pop(L,1);
        push_value(L,isfinite(a)&&isfinite(b)&&isfinite(x)&&isfinite(y)?(x>y&&a<=b?1.0:0.0):NAN);
        lua_rawseti(L,table,i);a=x;b=y;
    }
    return 1;
}
static int execute(lua_State *L) {
    Context *c=context(L);
    /* No standard libraries are opened: no io/os/debug/package/load,
       require, pcall, coroutine, filesystem, network or native modules. */
    luaL_newmetatable(L,"qh.series");
    const char *operators[]={"__add","__sub","__mul","__div","__pow","__unm"};
    for(int k=0;k<6;k++){
        lua_pushinteger(L,k);lua_pushcclosure(L,series_operation,1);lua_setfield(L,-2,operators[k]);
    }
    lua_pop(L,1);
    lua_pushcfunction(L,as_series);lua_setglobal(L,"SERIES");
    const char *columns[]={"O","H","L","C","V","OPEN_OI","OPI"};
    const char *derived[]={"OI_CHANGE","HL2","HLC3","OHLC4"};
    for(int k=0;k<QH_LUA_BAR_FIELDS+4;k++){
        new_series(L,c->count);
        for(int i=0;i<c->count;i++){
            const double *b=c->bars+QH_LUA_BAR_FIELDS*i;
            double x;
            if(k<QH_LUA_BAR_FIELDS)x=b[k];
            else switch(k-QH_LUA_BAR_FIELDS){
                case 0:x=b[6]-b[5];break;
                case 1:x=(b[1]+b[2])/2;break;
                case 2:x=(b[1]+b[2]+b[3])/3;break;
                default:x=(b[0]+b[1]+b[2]+b[3])/4;break;
            }
            push_value(L,x);lua_rawseti(L,-2,i+1);
        }
        lua_setglobal(L,k<QH_LUA_BAR_FIELDS?columns[k]:derived[k-QH_LUA_BAR_FIELDS]);
    }
    const char *aliases[][2]={{"OPEN","O"},{"HIGH","H"},{"LOW","L"},{"CLOSE","C"},{"VOL","V"},{"VOLUME","V"},{"OI","OPI"},{"CLOSE_OI","OPI"}};
    for(size_t i=0;i<sizeof(aliases)/sizeof(aliases[0]);i++){
        lua_getglobal(L,aliases[i][1]);lua_setglobal(L,aliases[i][0]);
    }
    lua_pushinteger(L,c->count);lua_setglobal(L,"N");
    const char *names[]={"MA","EMA","WMA","HHV","LLV","SUM"};
    for(int k=0;k<6;k++){
        lua_pushinteger(L,k);lua_pushcclosure(L,indicator,1);lua_setglobal(L,names[k]);
    }
    lua_getglobal(L,"WMA");lua_setglobal(L,"EMA2");
    const char *extended[]={NULL,"SMA","WILDER","HMA","DEMA","TEMA","STD"};
    for(int k=1;k<7;k++){
        lua_pushinteger(L,k);lua_pushcclosure(L,extended_indicator,1);lua_setglobal(L,extended[k]);
    }
    const char *pointwise_names[]={"ABS","REF","DMA"};
    for(int k=0;k<3;k++){
        lua_pushinteger(L,k);lua_pushcclosure(L,pointwise,1);lua_setglobal(L,pointwise_names[k]);
    }
    lua_pushcfunction(L,plot);lua_setglobal(L,"plot");
    lua_pushcfunction(L,cross);lua_setglobal(L,"CROSS");
    lua_sethook(L,limit_hook,LUA_MASKCOUNT,HOOK_COUNT);
    if(luaL_loadbufferx(L,c->source,c->source_size,"indicator","t")!=LUA_OK) return lua_error(L);
    lua_call(L,0,0);
    if(c->used==0)return luaL_error(L,"no plot output");
    return 0;
}
int qh_lua_formula(const char *source,size_t source_size,const double *bars,
                   int count,QHLuaPlot *plots,double *values,int capacity,
                   char *error,size_t error_size) {
    if(error&&error_size)error[0]=0;
    if(!source||source_size==0||source_size>32768||count<0||count>QH_LUA_MAX_BARS||
       (!bars&&count)||!plots||(!values&&count)||capacity<1||capacity>QH_LUA_MAX_PLOTS)return -1;
    Context c={.count=count,.capacity=capacity,.bars=bars,.plots=plots,.values=values,.source=source,.source_size=source_size};
    lua_State *L=lua_newstate(limited_alloc,&c);
    if(!L)return -1;
    *(Context**)lua_getextraspace(L)=&c;
    /* All allocation-heavy setup and script execution are protected. */
    lua_pushcfunction(L,execute);
    int rc=lua_pcall(L,0,0,0);
    if(rc!=LUA_OK&&error&&error_size){
        const char *m=lua_type(L,-1)==LUA_TSTRING?lua_tostring(L,-1):"Lua execution failed";
        snprintf(error,error_size,"%s",m?m:"Lua execution failed");
    }
    lua_close(L);
    return rc==LUA_OK?c.used:-1;
}
