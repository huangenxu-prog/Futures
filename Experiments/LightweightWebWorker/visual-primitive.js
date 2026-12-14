// Uses only public Lightweight Charts series primitive APIs. The chart retains
// time/price geometry, all gestures, axis scales and ordinary data rendering.
(()=>{
  const lower=(a,x)=>{let l=0,r=a.length;while(l<r){const m=(l+r)>>>1;if(a[m].time<x)l=m+1;else r=m;}return l;};
  class Primitive {
    constructor(kind){this.kind=kind;this.models=[];this.painted=0;this.requestUpdate=null;
      const owner=this;
      this.view={zOrder:()=>kind==='fills'?'bottom':'top',renderer:()=>({draw(target){owner.draw(target);}})};
    }
    attached(p){this.chart=p.chart;this.series=p.series;this.requestUpdate=p.requestUpdate;this.requestUpdate();}
    detached(){this.chart=this.series=this.requestUpdate=null;}
    paneViews(){return [this.view];}
    updateAllViews(){}
    setModels(models){this.models=models;this.requestUpdate?.();}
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
            const a=f.samples,l=Math.max(1,lower(a,range.from)-1),r=Math.min(a.length,lower(a,range.to)+2);
            for(let i=l;i<r;i++){
              const A=a[i-1],B=a[i];
              if(B.index!==A.index+1)continue;
              const xa=x(A.time),xb=x(B.time),a1=y(A.y1),a2=y(A.y2),b1=y(B.y1),b2=y(B.y2);
              const ta=y(A.top),ba=y(A.bottom),tb=y(B.top),bb=y(B.bottom);
              if(!valid(xa,xb,a1,a2,b1,b2,ta,ba,tb,bb)||xb<=xa)continue;
              // Clip the original fill anchors, then paint endpoint gradients
              // over the two half-strips. Visual approximation only; no signal
              // calculation or change to upstream price/color values.
              c.save();c.beginPath();c.moveTo(xa,a1);c.lineTo(xb,b1);c.lineTo(xb,b2);c.lineTo(xa,a2);c.closePath();c.clip();
              const mid=(xa+xb)/2;
              const gradient=(top,bottom,tc,bc)=>{const g=c.createLinearGradient(0,top,0,bottom===top?top+0.001:bottom);g.addColorStop(0,tc);g.addColorStop(1,bc);return g;};
              c.fillStyle=gradient(ta,ba,A.topColor,A.bottomColor);c.fillRect(xa,Math.min(a1,a2,b1,b2),mid-xa,Math.max(a1,a2,b1,b2)-Math.min(a1,a2,b1,b2));
              c.fillStyle=gradient(tb,bb,B.topColor,B.bottomColor);c.fillRect(mid,Math.min(a1,a2,b1,b2),xb-mid,Math.max(a1,a2,b1,b2)-Math.min(a1,a2,b1,b2));
              c.restore();painted++;
            }
          }
        }else{
          const a=this.models,l=Math.max(0,lower(a,range.from)),r=Math.min(a.length,lower(a,range.to)+1);
          for(let i=l;i<r;i++){
            const m=a[i],px=x(m.time),py=y(m.value);
            if(!valid(px,py)||px<0||px>mediaSize.width||py<0||py>mediaSize.height)continue;
            c.strokeStyle=m.color;c.lineWidth=1.5;c.beginPath();
            if(m.shape.includes('xcross')){c.moveTo(px-3,py-3);c.lineTo(px+3,py+3);c.moveTo(px-3,py+3);c.lineTo(px+3,py-3);}
            else{c.moveTo(px-3,py);c.lineTo(px+3,py);c.moveTo(px,py-3);c.lineTo(px,py+3);}
            c.stroke();painted++;
          }
        }
        c.restore();
      });
      this.painted=painted;
    }
  }
  globalThis.QihuiVisualPrimitive=Primitive;
})();
