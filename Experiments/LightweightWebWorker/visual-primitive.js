// Uses only public Lightweight Charts series primitive APIs. The chart retains
// time/price geometry, all gestures, axis scales and ordinary data rendering.
(()=>{
  const lower=(a,x)=>{let l=0,r=a.length;while(l<r){const m=(l+r)>>>1;if(a[m].time<x)l=m+1;else r=m;}return l;};
  const fontSize=size=>typeof size==='number'&&Number.isFinite(size)?Math.max(7,Math.min(36,size)):({tiny:9,small:11,normal:12,large:15,huge:18,auto:12}[String(size)]||12);
  class Primitive {
    constructor(kind){this.kind=kind;this.models=[];this.painted=0;this.requestUpdate=null;
      const owner=this;
      this.view={zOrder:()=>kind==='fills'?'bottom':'top',renderer:()=>({draw(target){owner.draw(target);}})};
    }
    attached(p){this.chart=p.chart;this.series=p.series;this.requestUpdate=p.requestUpdate;this.requestUpdate();}
    detached(){this.chart=this.series=this.requestUpdate=null;}
    paneViews(){return [this.view];}
    updateAllViews(){}
    setModels(models,bars=[]){
      this.models=models;
      if(['drawings','markers','labels'].includes(this.kind)){
        const set={lines:[],boxes:[],polylines:[],linefills:[],labels:[]};
        for(const m of models){
          if(m.kind)set[m.kind].push(m.object);
          else if(m.shape!=='glyph')set.labels.push(m);
        }
        this.scene=new QihuiVelaInteraction.DrawingSceneRenderer({
          timeToLogical:()=>{throw Error('Unresolved Pine time');},barAt:i=>bars[i]??null,
          theme:{fontFamily:'-apple-system, sans-serif',textColor:this.chart?.options().layout.textColor??'#ffffff'}
        });
        this.scene.setSet(set);
      }
      this.requestUpdate?.();}
    autoscaleInfo(from,to){
      const r=this.scene?.priceRange(from,to);
      return r?{priceRange:{minValue:r.min,maxValue:r.max},margins:{above:r.aboveMargin,below:r.belowMargin}}:null;
    }
    draw(target){
      if(!this.chart||!this.series)return;
      const scale=this.chart.timeScale(),range=scale.getVisibleRange();
      if(!range||typeof range.from!=='number'||typeof range.to!=='number')return;
      const x=t=>scale.timeToCoordinate(t),y=v=>this.series.priceToCoordinate(v),valid=(...v)=>v.every(q=>typeof q==='number'&&Number.isFinite(q));
      let painted=0;
      target.useMediaCoordinateSpace(({context:c,mediaSize})=>{
        c.save();c.beginPath();c.rect(0,0,mediaSize.width,mediaSize.height);c.clip();
        if(this.kind==='fills'){
          for(const f of this.models){
            let previous,gradient;
            const a=f.samples,l=Math.max(1,lower(a,range.from)-1),r=Math.min(a.length,lower(a,range.to)+2);
            for(let i=l;i<r;i++){
              const A=a[i-1],B=a[i];
              if(B.index!==A.index+1)continue;
              const xa=x(A.time),xb=x(B.time),a1=y(A.y1),a2=y(A.y2),b1=y(B.y1),b2=y(B.y2);
              // Port of Canvas2dBackend.drawFill @ 3f2e31d. Lightweight
              // supplies coordinates. The head bar styles the entire quad.
              const top=y(A.top),bottom=y(A.bottom);
              if(!valid(xa,xb,a1,a2,b1,b2,top,bottom)||xb<=xa)continue;
              if(A.topColor===A.bottomColor)c.fillStyle=A.topColor;
              else{
                if(!previous||previous.top!==top||previous.bottom!==bottom||
                    previous.tc!==A.topColor||previous.bc!==A.bottomColor){
                  gradient=c.createLinearGradient(0,top,0,bottom===top?top+1:bottom);
                  gradient.addColorStop(0,A.topColor);gradient.addColorStop(1,A.bottomColor);
                  previous={top,bottom,tc:A.topColor,bc:A.bottomColor};
                }
                c.fillStyle=gradient;
              }
              c.beginPath();c.moveTo(xa,a1);c.lineTo(xb,b1);
              c.lineTo(xb,b2);c.lineTo(xa,a2);c.closePath();c.fill();painted++;
            }
          }
        }else if(this.kind==='brokenLine'){
          // Native Lightweight series owns the axis/autoscale. Vela's pinned
          // contiguous-run helper owns gap geometry; never bridge missing rows.
          for(const line of this.models){
            const a=line.data,l=Math.max(0,lower(a,range.from)-1),r=Math.min(a.length-1,lower(a,range.to)+1);
            const runs=QihuiVelaInteraction.closeRuns(l,r,i=>{
              const p=a[i],px=x(p.time),py=typeof p.value==='number'?y(p.value):null;
              return valid(px,py)?{x:px,y:py,color:p.color||line.color||'#b0b0b0'}:null;
            });
            c.lineWidth=Math.max(1,Math.min(4,Math.round(line.width)));c.lineJoin='round';
            c.setLineDash(line.lineStyle?.includes('dash')?[6,4]:line.lineStyle?.includes('dot')?[2,2]:[]);
            for(const run of runs)for(let i=1;i<run.length;i++){
              const a=run[i-1],b=run[i];
              c.strokeStyle=b.color;c.beginPath();c.moveTo(a.x,a.y);
              if(line.style==='style_steplinebr')c.lineTo(b.x,a.y);
              c.lineTo(b.x,b.y);c.stroke();painted++;
            }
          }
        }else if(this.kind==='tables'){
          // Reuse Vela's actual Canvas table painter, not a visual imitation.
          for(const table of this.models){
            const cells=table.cells.map(row=>row.map(cell=>cell?{
              text:cell.text,textColor:cell.color,bgColor:cell.background,
              hAlign:['left','right','center'].includes(cell.align)?cell.align:'center',
              vAlign:['top','bottom'].includes(cell.valign)?cell.valign:'center',
              textSize:cell.size,fontFamily:cell.fontFamily==='monospace'?'monospace':'default',
              bold:cell.bold,italic:cell.italic,width:cell.width,height:cell.height,
              merged:cell.merged,tooltip:cell.tooltip
            }:null));
            const model={id:'table',paneId:'price',position:table.position,rows:table.rows,columns:table.columns,
              bgColor:table.background,frameColor:table.frameColor,frameWidth:table.frameWidth,
              borderColor:table.borderColor,borderWidth:table.borderWidth,cells,merges:table.merges};
            QihuiVelaInteraction.paintTable(c,model,{paneHeight:mediaSize.height,plotWidth:mediaSize.width,
              theme:{fontFamily:'-apple-system, BlinkMacSystemFont, sans-serif',textColor:'#ffffff'}},[]);
            painted+=cells.flat().filter(cell=>cell&&!cell.merged).length;
          }
        }else{
          this.scene?.render(c,mediaSize.width,mediaSize.height,i=>scale.logicalToCoordinate(i),y);
          if(this.kind==='drawings'){painted=this.models.length;c.restore();return;}
          const a=this.models,l=Math.max(0,lower(a,range.from)),r=Math.min(a.length,lower(a,range.to)+1);
          for(let i=l;i<r;i++){
            const m=a[i],px=x(m.time);
            if(this.kind==='markers'&&m.shape==='glyph'){
              if(!valid(px)||px<0||px>mediaSize.width)continue;
              const size=fontSize(m.size),pad=4;
              if(mediaSize.height<size+2*pad)continue;
              c.font=size+'px sans-serif';c.textAlign='center';c.textBaseline='middle';c.fillStyle=m.color;
              c.fillText(m.text,px,m.location==='top'?pad+size/2:mediaSize.height-pad-size/2);
              painted++;continue;
            }
            if(valid(px)&&px>=0&&px<=mediaSize.width)painted++;
          }
        }
        c.restore();
      });
      this.painted=painted;
    }
  }
  globalThis.QihuiVisualPrimitive=Primitive;
})();
