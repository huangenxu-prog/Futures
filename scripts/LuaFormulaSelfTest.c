#include "qh_lua_formula.h"
#include "ta_common.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
static double bars[5*100];
static QHLuaPlot plots[48];
static double values[48*100];
static char error[512];
static int run(const char*s){return qh_lua_formula(s,strlen(s),bars,100,plots,values,48,error,sizeof(error));}
int main(void){
    assert(TA_Initialize()==TA_SUCCESS);
    for(int i=0;i<100;i++){double x=100+i;for(int k=0;k<4;k++)bars[5*i+k]=x;bars[5*i+4]=1;}
    assert(run("plot('LINE1',EMA(EMA(C,20),50),'yellow',3)\nplot('LINE2',EMA(C,50),'green',3)")==2);
    assert(!strcmp(plots[0].name,"LINE1")&&plots[0].width==3);
    assert(isnan(values[67])&&isfinite(values[68]));
    assert(isnan(values[100+48])&&fabs(values[100+49]-124.5)<1e-9);
    assert(run("while true do end")==-1&&strstr(error,"instruction limit"));
    assert(run("return os.execute('id')")==-1);
    assert(run("return require('io')")==-1);
    assert(run("return load('return 1')")==-1);
    assert(run("plot('bad',C,'red',100)")==-1);
    assert(run("local a={} for i=1,10000000 do a[i]={i,i,i} end")==-1);
    assert(run("plot('ok',MA(C,3),'red',1)")==1);
    assert(fabs(values[2]-101)<1e-9);
    puts("Lua 5.4 sandbox, nested official TA-Lib and resource bounds passed");
    return 0;
}
