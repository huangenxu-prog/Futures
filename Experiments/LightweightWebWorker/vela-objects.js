// AGPL-3.0-only LuxAlgo/Vela-pinets 1b37857e77c0d879dbd81e3f17d967ec214f16b1 + Vela identity 3f2e31d. See Vela-PineTS-AGPL.txt in Vela/licenses. esbuild 0.25.12, unminified.
"use strict";
var VelaObjects = (() => {
  var __defProp = Object.defineProperty;
  var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
  var __getOwnPropNames = Object.getOwnPropertyNames;
  var __hasOwnProp = Object.prototype.hasOwnProperty;
  var __export = (target, all) => {
    for (var name in all)
      __defProp(target, name, { get: all[name], enumerable: true });
  };
  var __copyProps = (to, from, except, desc) => {
    if (from && typeof from === "object" || typeof from === "function") {
      for (let key of __getOwnPropNames(from))
        if (!__hasOwnProp.call(to, key) && key !== except)
          __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
    }
    return to;
  };
  var __toCommonJS = (mod) => __copyProps(__defProp({}, "__esModule", { value: true }), mod);

  // A/objects.ts
  var objects_exports = {};
  __export(objects_exports, {
    IdentityMap: () => IdentityMap,
    toBoxes: () => toBoxes,
    toLabels: () => toLabels,
    toLinefills: () => toLinefills,
    toLines: () => toLines,
    toPolylines: () => toPolylines
  });

  // A/src/pinets/PineRun.ts
  function asString(value) {
    return typeof value === "string" ? value : void 0;
  }

  // A/src/pinets/colors.ts
  function isVisibleColor(color) {
    if (typeof color !== "string") return false;
    const s = color.trim();
    if (!s) return false;
    const lower = s.toLowerCase();
    if (lower === "na" || lower === "nan") return false;
    const hex8 = /^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})$/.exec(s);
    if (hex8 && parseInt(hex8[1] ?? "ff", 16) === 0) return false;
    if (/^rgba\([^)]*,\s*0(?:\.0+)?\s*\)$/i.test(s)) return false;
    return true;
  }
  function normColor(color, fallback) {
    return isVisibleColor(color) ? color.trim() : fallback;
  }

  // A/src/pinets/drawings.ts
  function liveObjects(plot) {
    const points = plot.data;
    if (points.length === 0) return [];
    const value = points[points.length - 1]?.value;
    return Array.isArray(value) ? value : [];
  }
  function coerceNum(v) {
    if (typeof v === "number") return Number.isFinite(v) ? v : void 0;
    if (v && typeof v === "object") {
      const o = v;
      if (Array.isArray(o.data)) {
        const off = typeof o.offset === "number" ? o.offset : 0;
        const x = o.data[o.data.length - 1 - off];
        return typeof x === "number" && Number.isFinite(x) ? x : void 0;
      }
    }
    return void 0;
  }
  function normXLoc(raw) {
    const s = (asString(raw) ?? "").toLowerCase();
    return s === "bt" || s.includes("time") ? "bar_time" : "bar_index";
  }
  function normExtend(raw) {
    const s = (asString(raw) ?? "none").toLowerCase();
    if (s === "b" || s === "both") return "both";
    if (s === "l" || s === "left") return "left";
    if (s === "r" || s === "right") return "right";
    return "none";
  }
  function lineStyleOf(raw) {
    const s = (asString(raw) ?? "").toLowerCase();
    if (s.includes("dot")) return "dotted";
    if (s.includes("dash")) return "dashed";
    return "solid";
  }
  function resolveLineColor(raw) {
    if (raw === void 0) return { invisible: false };
    if (raw === null) return { invisible: true };
    if (typeof raw === "number") return { invisible: true };
    if (typeof raw === "string") {
      if (raw === "") return { invisible: false };
      const c = normColor(raw);
      return c ? { color: c, invisible: false } : { invisible: true };
    }
    return { invisible: true };
  }
  function lineFromObject(o, id) {
    const x1 = coerceNum(o.x1);
    const y1 = coerceNum(o.y1);
    const x2 = coerceNum(o.x2);
    const y2 = coerceNum(o.y2);
    if (x1 === void 0 || y1 === void 0 || x2 === void 0 || y2 === void 0) return null;
    const styleStr = (asString(o.style) ?? "").toLowerCase();
    const arrowLeft = styleStr === "style_arrow_left" || styleStr === "style_arrow_both";
    const arrowRight = styleStr === "style_arrow_right" || styleStr === "style_arrow_both";
    const { color, invisible } = resolveLineColor(o.color);
    return {
      id,
      paneId: "unrouted",
      xloc: normXLoc(o.xloc),
      x1,
      y1,
      x2,
      y2,
      extend: normExtend(o.extend),
      color,
      invisible,
      width: Math.max(1, coerceNum(o.width) ?? 1),
      style: lineStyleOf(o.style),
      arrowLeft,
      arrowRight,
      overlay: o.force_overlay === true
    };
  }
  function toLines(plot, instanceId, ids) {
    const out = [];
    for (const o of liveObjects(plot)) {
      if (o._deleted === true) continue;
      const ln = lineFromObject(o, ids.next(instanceId, "line", String(o.id ?? out.length)));
      if (ln) out.push(ln);
    }
    return out;
  }
  function toLinefills(plot, instanceId, ids) {
    const out = [];
    for (const o of liveObjects(plot)) {
      if (o._deleted === true) continue;
      const l1 = o.line1;
      const l2 = o.line2;
      if (!l1 || !l2) continue;
      const id = ids.next(instanceId, "linefill", String(o.id ?? out.length));
      const line1 = lineFromObject(l1, `${id}:a`);
      const line2 = lineFromObject(l2, `${id}:b`);
      if (!line1 || !line2) continue;
      out.push({ id, paneId: "unrouted", line1, line2, color: normColor(o.color), overlay: o.force_overlay === true });
    }
    return out;
  }
  function nearestNamedSize(px) {
    if (px <= 0) return "auto";
    if (px <= 9) return "tiny";
    if (px <= 12) return "small";
    if (px <= 17) return "normal";
    if (px <= 28) return "large";
    return "huge";
  }
  function normTextSize(raw) {
    if (typeof raw === "number" && Number.isFinite(raw)) return nearestNamedSize(raw);
    const s = (asString(raw) ?? "").toLowerCase();
    return s === "tiny" || s === "small" || s === "normal" || s === "large" || s === "huge" ? s : "auto";
  }
  function normHAlign(raw) {
    const s = (asString(raw) ?? "").toLowerCase();
    return s === "left" || s === "right" ? s : "center";
  }
  function normVAlign(raw) {
    const s = (asString(raw) ?? "").toLowerCase();
    return s === "top" || s === "bottom" ? s : "center";
  }
  function normFont(raw) {
    return (asString(raw) ?? "").toLowerCase().includes("mono") ? "monospace" : "default";
  }
  function toBoxes(plot, instanceId, ids) {
    const out = [];
    for (const o of liveObjects(plot)) {
      if (o._deleted === true) continue;
      const left = coerceNum(o.left);
      const top = coerceNum(o.top);
      const right = coerceNum(o.right);
      const bottom = coerceNum(o.bottom);
      if (left === void 0 || top === void 0 || right === void 0 || bottom === void 0) continue;
      const fmt = (asString(o.text_formatting) ?? "").toLowerCase();
      const textStr = asString(o.text);
      out.push({
        id: ids.next(instanceId, "box", String(o.id ?? out.length)),
        paneId: "unrouted",
        xloc: normXLoc(o.xloc),
        left,
        top,
        right,
        bottom,
        extend: normExtend(o.extend),
        bgColor: normColor(o.bgcolor),
        borderColor: normColor(o.border_color),
        borderWidth: Math.max(0, coerceNum(o.border_width) ?? 1),
        borderStyle: lineStyleOf(o.border_style),
        text: textStr && textStr.length > 0 ? textStr : void 0,
        textColor: normColor(o.text_color),
        textSize: normTextSize(o.text_size),
        hAlign: normHAlign(o.text_halign),
        vAlign: normVAlign(o.text_valign),
        wrap: (asString(o.text_wrap) ?? "").toLowerCase().includes("auto"),
        fontFamily: normFont(o.text_font_family),
        bold: fmt.includes("bold"),
        italic: fmt.includes("italic"),
        overlay: o.force_overlay === true
      });
    }
    return out;
  }
  var LABEL_STYLES = [
    "label_up",
    "label_down",
    "label_left",
    "label_right",
    "label_center",
    "label_lower_left",
    "label_lower_right",
    "label_upper_left",
    "label_upper_right",
    "circle",
    "square",
    "diamond",
    "flag",
    "arrowup",
    "arrowdown",
    "triangleup",
    "triangledown",
    "cross",
    "xcross",
    "text_outline",
    "none"
  ];
  function normLabelStyle(raw) {
    const s = (asString(raw) ?? "").toLowerCase().replace(/^style_/, "");
    return LABEL_STYLES.includes(s) ? s : "label_down";
  }
  function normYLoc(raw) {
    const s = (asString(raw) ?? "").toLowerCase();
    if (s === "ab" || s.includes("above")) return "abovebar";
    if (s === "bl" || s.includes("below")) return "belowbar";
    return "price";
  }
  function normLabelSize(raw) {
    if (typeof raw === "number" && Number.isFinite(raw)) return nearestNamedSize(raw);
    const s = (asString(raw) ?? "").toLowerCase();
    return s === "auto" || s === "tiny" || s === "small" || s === "large" || s === "huge" ? s : "normal";
  }
  function toLabels(plot, instanceId, ids) {
    const out = [];
    for (const o of liveObjects(plot)) {
      if (o._deleted === true) continue;
      const x = coerceNum(o.x);
      const yloc = normYLoc(o.yloc);
      const yRaw = coerceNum(o.y);
      if (x === void 0) continue;
      if (yloc === "price" && yRaw === void 0) continue;
      const textStr = asString(o.text);
      const tip = asString(o.tooltip);
      const { color, invisible } = resolveLineColor(o.color);
      out.push({
        id: ids.next(instanceId, "label", String(o.id ?? out.length)),
        paneId: "unrouted",
        xloc: normXLoc(o.xloc),
        x,
        y: yRaw ?? 0,
        yloc,
        text: textStr && textStr.length > 0 ? textStr : void 0,
        style: normLabelStyle(o.style),
        color,
        noFill: invisible,
        textColor: normColor(o.textcolor),
        size: normLabelSize(o.size),
        textAlign: normHAlign(o.textalign),
        tooltip: tip && tip.length > 0 ? tip : void 0,
        fontFamily: normFont(o.text_font_family),
        overlay: o.force_overlay === true
      });
    }
    return out;
  }
  function toPolylines(plot, instanceId, ids) {
    const out = [];
    for (const o of liveObjects(plot)) {
      if (o._deleted === true) continue;
      const rawPts = Array.isArray(o.points) ? o.points : [];
      const plXloc = normXLoc(o.xloc);
      const points = [];
      for (const rp of rawPts) {
        const price = coerceNum(rp.price);
        const idx = coerceNum(rp.index);
        const tm = coerceNum(rp.time);
        const primary = plXloc === "bar_time" ? tm : idx;
        const fallback = plXloc === "bar_time" ? idx : tm;
        let x;
        let xloc;
        if (primary !== void 0) {
          x = primary;
          xloc = plXloc;
        } else if (fallback !== void 0) {
          x = fallback;
          xloc = plXloc === "bar_time" ? "bar_index" : "bar_time";
        } else {
          continue;
        }
        if (price === void 0) continue;
        points.push({ xloc, x, price });
      }
      if (points.length < 2) continue;
      const styleStr = (asString(o.line_style) ?? "").toLowerCase();
      out.push({
        id: ids.next(instanceId, "polyline", String(o.id ?? out.length)),
        paneId: "unrouted",
        points,
        curved: o.curved === true,
        closed: o.closed === true,
        lineColor: normColor(o.line_color),
        fillColor: normColor(o.fill_color),
        lineWidth: Math.max(1, coerceNum(o.line_width) ?? 1),
        lineStyle: lineStyleOf(o.line_style),
        arrowLeft: styleStr === "style_arrow_left" || styleStr === "style_arrow_both",
        arrowRight: styleStr === "style_arrow_right" || styleStr === "style_arrow_both",
        overlay: o.force_overlay === true
      });
    }
    return out;
  }

  // V/src/core/model/identity.ts
  function stableSeriesId(parts) {
    const normTitle = parts.title.trim().toLowerCase().replace(/\s+/g, "-");
    return `${parts.instanceId}:${parts.kind}:${normTitle}#${parts.ordinal}`;
  }

  // A/src/pinets/identityMap.ts
  var IdentityMap = class {
    ordinals = /* @__PURE__ */ new Map();
    next(instanceId, kind, title) {
      const bucket = `${kind}:${title.trim().toLowerCase()}`;
      const ordinal = this.ordinals.get(bucket) ?? 0;
      this.ordinals.set(bucket, ordinal + 1);
      return stableSeriesId({ instanceId, kind, title, ordinal });
    }
  };
  return __toCommonJS(objects_exports);
})();
