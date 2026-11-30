#include "qh_lua_formula.h"
#include "ta_common.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
static double bars[QH_LUA_BAR_FIELDS*100];
static QHLuaPlot plots[48];
static double values[48*100];
static char error[512];
static int run(const char*s){return qh_lua_formula(s,strlen(s),bars,100,plots,values,48,error,sizeof(error));}
int main(void){
    assert(TA_Initialize()==TA_SUCCESS);
    for(int i=0;i<100;i++){double x=100+i;for(int k=0;k<4;k++)bars[QH_LUA_BAR_FIELDS*i+k]=x;bars[QH_LUA_BAR_FIELDS*i+4]=1;bars[QH_LUA_BAR_FIELDS*i+5]=200+i;bars[QH_LUA_BAR_FIELDS*i+6]=205+i;}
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
    assert(run("plot('oi',OI_CHANGE,'auto',2,'histogram')")==1);
    assert(plots[0].style==3&&values[0]==5&&values[99]==5);
    bars[QH_LUA_BAR_FIELDS*2+5]=NAN;
    assert(run("plot('oi',OI_CHANGE,'auto',1)")==1&&isnan(values[2]));
    assert(run("plot('close_oi',OPI,'auto',1,'dash')")==1&&plots[0].style==1&&values[2]==207);
    assert(run("plot('ref',REF(C,2),'auto',1,'dot')")==1&&plots[0].style==2&&isnan(values[1])&&values[2]==100);
    assert(run("plot('future',REF(C,-1),'auto',1)")==-1);
    assert(run("plot('dma',DMA(C,0.5),'auto',1)")==1&&values[0]==100&&values[1]==100.5&&values[2]==101.25);
    assert(run("plot('abs',ABS(OI_CHANGE),'auto',1)")==1&&values[0]==5&&isnan(values[2]));
    assert(run("plot('hl2',HL2,'auto',1)")==1&&values[4]==104);
    assert(run("plot('alias',EMA2(C,2),'auto',1)")==1&&fabs(values[1]-(302.0/3))<1e-9);
    assert(run("plot('bad',C,'auto',1,'unknown')")==-1);
    assert(run("plot('standard',EMA(C,3),'auto',1)")==1);
    assert(isnan(values[0])&&isnan(values[1])&&values[2]==101);
    assert(run("plot('removed',QH_EMA(C,3),'auto',1)")==-1);
    assert(run("plot('arithmetic',SERIES((3*C+H+L+O)/6),'auto',1)")==1&&values[4]==104);
    assert(run("plot('arithmetic',-C+2,'auto',1)")==1&&values[4]==-102);
    assert(run("plot('sma',SMA(C,3,1),'auto',1)")==1);
    assert(values[0]==100&&fabs(values[1]-(100+1.0/3))<1e-9);
    assert(run("plot('bad',SMA(C,3,4),'auto',1)")==-1);
    assert(run("plot('wilder',WILDER(C,3),'auto',1)")==1);
    assert(isnan(values[1])&&values[2]==101&&fabs(values[3]-(101+2.0/3))<1e-9);
    assert(run("plot('hma',HMA(C,4),'auto',1)")==1&&isnan(values[3])&&fabs(values[4]-104)<1e-9);
    assert(run("plot('dema',DEMA(C,3),'auto',1)")==1&&isnan(values[3])&&fabs(values[4]-104)<1e-9);
    assert(run("plot('tema',TEMA(C,3),'auto',1)")==1&&isnan(values[5])&&fabs(values[6]-106)<1e-9);
    assert(run("plot('std',STD(C,3),'auto',1)")==1&&isnan(values[1])&&fabs(values[2]-sqrt(2.0/3))<1e-9);
    assert(run("plot('std1',STD(C,1),'auto',1)")==1&&values[0]==0);
    assert(run("plot('gap',EMA(OI_CHANGE,3),'auto',1)")==1&&isnan(values[0])&&isnan(values[2])&&isnan(values[3])&&values[5]==5);
    assert(run("plot('gap_wilder',WILDER(OI_CHANGE,3),'auto',1)")==1&&isnan(values[3])&&isnan(values[4])&&values[5]==5);
    /* Every rolling kernel shares warm-up, period-one and gap rules. */
    const char *kernels[]={"MA","EMA","WMA","HHV","LLV","SUM","DEMA","TEMA"};
    char source[200];
    for(size_t k=0;k<sizeof(kernels)/sizeof(kernels[0]);k++){
        snprintf(source,sizeof(source),"plot('unit',%s(OI_CHANGE,1),'auto',1)",kernels[k]);
        assert(run(source)==1&&values[0]==5&&isnan(values[2])&&values[3]==5);
        snprintf(source,sizeof(source),"plot('gap',%s(OI_CHANGE,3),'auto',1)",kernels[k]);
        assert(run(source)==1&&isnan(values[0])&&isnan(values[2])&&isnan(values[3])&&isnan(values[4]));
        int first=(k==6?7:k==7?9:5);
        assert(isfinite(values[first])&&fabs(values[first]-(k==5?15:5))<1e-9);
    }
    puts("Lua 5.4 sandbox, native compatible smoothing, fields and styles passed");
    return 0;
}
