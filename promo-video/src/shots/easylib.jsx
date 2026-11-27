import React from 'react';
import {shot, onRender} from '../engine.js';
import {useShotState, stageAt} from '../film-store.js';

const q = (id, sel) => document.querySelector(`section[data-shot="${id}"] ${sel}`);
const clamp01 = v => Math.max(0, Math.min(1, v));

const THEMES = [
  {name: '纯净白', bg: '#FFFFFF', text: '#222428', stage: '#F3F5F9', dark: false},
  {name: '象牙纸', bg: '#FAF8F3', text: '#2D2924', stage: '#F1ECE1', dark: false},
  {name: '羊皮纸', bg: '#F5EEDB', text: '#3B3126', stage: '#EAE0C8', dark: false},
  {name: '松烟绿', bg: '#E1EDE2', text: '#233326', stage: '#D4E4D6', dark: false},
  {name: '海天青', bg: '#E7F0F7', text: '#1E2D3B', stage: '#D9E7F2', dark: false},
  {name: '暖夜灰', bg: '#272A2E', text: '#CFD3DA', stage: '#1A1D21', dark: true},
  {name: '深夜黑', bg: '#121315', text: '#BFC4CC', stage: '#090A0C', dark: true},
];

/* ========== SHOT 1: OPENING ========== */
export function OpeningView({shot: s}) {
  return (
    <div className="s-open">
      <div className="open-spine" />
      <svg className="open-ribbon" viewBox="0 0 78 186">
        <defs>
          <linearGradient id="ribG" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#FFCA57" />
            <stop offset="55%" stopColor="#F59E2D" />
            <stop offset="100%" stopColor="#D97714" />
          </linearGradient>
        </defs>
        <path d="M0 0 L78 0 L78 182 L39 152 L0 182 Z" fill="url(#ribG)" />
      </svg>
      <div className="open-icon-wrap">
        <img src="app-icon.svg" alt="EasyLib" />
      </div>
      <div className="open-brand-en">{s.headlineEn}</div>
      <div className="open-brand-zh">{s.headline}</div>
      <div className="open-sub">{s.description}</div>
      <div className="open-pills">
        <span className="open-pill">零第三方依赖</span>
        <span className="open-pill">EPUB · PDF · TXT</span>
        <span className="open-pill">免费 Apple ID 直装</span>
      </div>
    </div>
  );
}

export const buildOpening = tl => {
  const s = shot('opening');
  const sec = document.querySelector('section[data-shot="opening"]');
  // Poster covers frames 0..9 (0.0s-0.3s) and fades out cleanly 0.3s-0.6s
  tl.fromTo('#poster', {opacity: 1}, {opacity: 0, duration: 0.3, ease: 'none'}, 0.3);

  tl.set(sec, {opacity: 1}, s.start);
  tl.fromTo(q('opening', '.open-icon-wrap'), {y: 34, scale: 0.88, opacity: 0}, {y: 0, scale: 1, opacity: 1, duration: 0.85, ease: 'power3.out'}, 0.55);
  tl.fromTo(q('opening', '.open-ribbon'), {y: -200}, {y: 0, duration: 0.72, ease: 'power3.out'}, 0.55);
  tl.fromTo(q('opening', '.open-brand-en'), {y: 26, opacity: 0}, {y: 0, opacity: 1, duration: 0.65, ease: 'power3.out'}, 1.15);
  tl.fromTo(q('opening', '.open-brand-zh'), {y: 24, opacity: 0}, {y: 0, opacity: 1, duration: 0.65, ease: 'power3.out'}, 1.45);
  tl.fromTo(q('opening', '.open-sub'), {y: 18, opacity: 0}, {y: 0, opacity: 1, duration: 0.6, ease: 'power2.out'}, 1.75);
  tl.fromTo(q('opening', '.open-pills'), {y: 20, opacity: 0}, {y: 0, opacity: 1, duration: 0.65, ease: 'power2.out'}, 2.35);
  tl.to(q('opening', '.s-open'), {scale: 1.03, duration: 3.0, ease: 'none'}, 2.8);
  tl.to(sec, {opacity: 0, duration: 0.35, ease: 'power2.in'}, s.end - 0.35);
};

/* ========== SHOT 2: BOOKSHELF & WI-FI TRANSFER ========== */
export function BookshelfView({shot: s}) {
  const done = useShotState(l => l >= 3.375);
  return (
    <div className="s-shelf">
      <div className="shelf-phone-wrap">
        <div className="phone-bezel">
          <img src="shelf.png" alt="EasyLib Bookshelf" />
        </div>
      </div>
      <div className="shelf-right">
        <div className="en-eyebrow">{s.headlineEn}</div>
        <div className="zh-heading">{s.headline}</div>
        <div className="zh-sub">{s.description}</div>
        <div className="wifi-panel">
          <div className="wifi-bar">
            <span className="wifi-url">http://192.168.0.100:8089</span>
            <span className="wifi-status">{done ? '● 传输完成' : '● 局域网传书中'}</span>
          </div>
          <div className="upload-list">
            <div className="upload-item">
              <div className="upload-meta">
                <span className="fmt-badge fmt-epub">EPUB</span>
                <span className="upload-name">道德经.epub</span>
                <span className="upload-size">1.2 MB</span>
              </div>
              <div className="prog-track"><div className="prog-fill fill-1" style={{width: '0%'}} /></div>
            </div>
            <div className="upload-item">
              <div className="upload-meta">
                <span className="fmt-badge fmt-txt">TXT</span>
                <span className="upload-name">世说新语.txt</span>
                <span className="upload-size">860 KB</span>
              </div>
              <div className="prog-track"><div className="prog-fill fill-2" style={{width: '0%'}} /></div>
            </div>
            <div className="upload-item">
              <div className="upload-meta">
                <span className="fmt-badge fmt-pdf">PDF</span>
                <span className="upload-name">Swift Architecture Guide.pdf</span>
                <span className="upload-size">2.4 MB</span>
              </div>
              <div className="prog-track"><div className="prog-fill fill-3" style={{width: '0%'}} /></div>
            </div>
          </div>
          <div className="upload-done-banner" style={{opacity: done ? 1 : 0}}>
            <span>✓ 已自动去重并入库至 iPhone 书架</span>
            <span>3 / 3</span>
          </div>
        </div>
        <div className="import-channels">
          <span className="channel-chip">系统「文件」/ iCloud</span>
          <span className="channel-chip">AirDrop / 微信打开</span>
          <span className="channel-chip">局域网 Wi-Fi :8089</span>
          <span className="channel-chip">Mac 访达共享</span>
        </div>
      </div>
    </div>
  );
}

export const buildBookshelf = tl => {
  const s = shot('bookshelf');
  const sec = document.querySelector('section[data-shot="bookshelf"]');
  tl.fromTo(sec, {opacity: 0}, {opacity: 1, duration: 0.35, ease: 'power2.out'}, s.start);
  tl.fromTo(q('bookshelf', '.shelf-phone-wrap'), {x: -60, opacity: 0}, {x: 0, opacity: 1, duration: 0.8, ease: 'power3.out'}, s.start + 0.1);
  tl.fromTo(q('bookshelf', '.shelf-right'), {x: 50, opacity: 0}, {x: 0, opacity: 1, duration: 0.8, ease: 'power3.out'}, s.start + 0.25);
  tl.fromTo(q('bookshelf', '.fill-1'), {width: '8%'}, {width: '100%', duration: 1.9, ease: 'power2.inOut'}, s.start + 0.9);
  tl.fromTo(q('bookshelf', '.fill-2'), {width: '4%'}, {width: '100%', duration: 2.1, ease: 'power2.inOut'}, s.start + 1.1);
  tl.fromTo(q('bookshelf', '.fill-3'), {width: '0%'}, {width: '100%', duration: 2.0, ease: 'power2.inOut'}, s.start + 1.35);
  tl.to(q('bookshelf', '.shelf-phone-wrap'), {scale: 1.04, y: -8, duration: 2.4, ease: 'power2.out'}, s.start + 3.4);
  tl.to(sec, {opacity: 0, duration: 0.35, ease: 'power2.in'}, s.end - 0.35);
};

/* ========== SHOT 3: 7 EYE-CARE THEMES ========== */
export function ThemesView({shot: s}) {
  // Cycle through all 7 authentic themes from BookContentTypes.swift
  const idx = useShotState(l => stageAt(l, [0.7, 1.4, 2.0, 3.0, 4.0, 4.5]));
  const theme = THEMES[Math.min(idx, THEMES.length - 1)];
  return (
    <div className="s-themes" style={{background: theme.stage}}>
      <div className="themes-header">
        <div className="en-eyebrow" style={{color: theme.dark ? '#6CB8FF' : '#1978F0'}}>{s.headlineEn}</div>
        <div className="zh-heading" style={{color: theme.dark ? '#F1F4F8' : '#1A1F28'}}>{s.headline}</div>
        <div className="zh-sub" style={{color: theme.dark ? '#9CA5B4' : '#546070'}}>{s.description}</div>
      </div>
      <div className="theme-stage-card" style={{background: theme.bg, color: theme.text}}>
        <div className="theme-card-top">
          <span>道德经 · 第八章 上善若水</span>
          <span>当前底色：{theme.name}</span>
        </div>
        <div className="theme-card-title">第八章 上善若水</div>
        <p className="theme-card-text">
          上善若水。水善利万物而不争，处众人之所恶，故几于道。居善地，心善渊，与善仁，言善信，政善治，事善能，动善时。夫唯不争，故无尤。
        </p>
      </div>
      <div className="theme-swatches-bar" style={{background: theme.dark ? 'rgba(32,36,42,0.92)' : 'rgba(255,255,255,0.92)'}}>
        {THEMES.map((t, i) => (
          <div
            key={t.name}
            className={'theme-swatch-item' + (i === idx ? ' active' : '')}
            style={i !== idx && theme.dark ? {color: '#CFD5DF'} : undefined}
          >
            <span className="theme-dot" style={{background: t.bg}} />
            <span>{t.name}</span>
          </div>
        ))}
      </div>
    </div>
  );
}

export const buildThemes = tl => {
  const s = shot('themes');
  const sec = document.querySelector('section[data-shot="themes"]');
  tl.fromTo(sec, {opacity: 0}, {opacity: 1, duration: 0.35, ease: 'power2.out'}, s.start);
  tl.fromTo(q('themes', '.theme-stage-card'), {y: 36, scale: 0.96, opacity: 0}, {y: 0, scale: 1, opacity: 1, duration: 0.75, ease: 'power3.out'}, s.start + 0.1);
  tl.to(q('themes', '.theme-stage-card'), {scale: 1.03, duration: 6.5, ease: 'none'}, s.start + 0.9);
  tl.to(sec, {opacity: 0, duration: 0.35, ease: 'power2.in'}, s.end - 0.35);
};

/* ========== SHOT 4: PULL-DOWN BOOKMARK & HIGHLIGHTS ========== */
export function AnnotationsView({shot: s}) {
  const stage = useShotState(l => stageAt(l, [0.8, 2.125, 3.6, 5.25]));
  const pinned = stage >= 2;
  const showToolbar = stage === 3;
  const showThought = stage >= 4;

  return (
    <div className="s-notes">
      <div className="notes-copy">
        <div className="en-eyebrow">{s.headlineEn}</div>
        <div className="zh-heading">{s.headline}</div>
        <div className="zh-sub">{s.description}</div>
        <div className="import-channels" style={{marginTop: 34}}>
          <span className="channel-chip">下拉丝带书签</span>
          <span className="channel-chip">4 色荧光 / 波浪线</span>
          <span className="channel-chip">文末「注」角标</span>
          <span className="channel-chip">一键导出 Markdown</span>
        </div>
      </div>

      <div className="reader-macro">
        <div className="macro-pull-curtain">
          <span className="macro-pull-text">{pinned ? '✓ 已添加本页书签' : '↑ 松手添加书签'}</span>
          <svg width="42" height="82" viewBox="0 0 42 82">
            <path d="M0 0 L42 0 L42 78 L21 62 L0 78 Z" fill="#D97714" />
          </svg>
        </div>

        <svg className="macro-ribbon-pinned" viewBox="0 0 44 74" style={{opacity: pinned ? 1 : 0}}>
          <path d="M0 0 L44 0 L44 70 L22 55 L0 70 Z" fill="#E58B1C" />
        </svg>

        <div className="macro-sheet">
          <div className="macro-meta">道德经 · 第八章 上善若水</div>
          <p className="macro-p">
            <span className="macro-hl-wrap" style={{background: 'transparent'}}>
              上善若水。水善利万物而不争，处众人之所恶，故几于道。
            </span>
            {showThought && <span className="macro-note-badge">注</span>}
            居善地，心善渊，与善仁，言善信，政善治，事善能，动善时。
          </p>
          <p className="macro-p">
            持而盈之，不如其已；揣而锐之，不可长保。金玉满堂，莫之能守；富贵而骄，自遗其咎。功遂身退，天之道也。
          </p>
        </div>

        <div className="macro-toolbar" style={{opacity: showToolbar ? 1 : 0}}>
          <span className="tb-dot" style={{background: '#FAD148'}} />
          <span className="tb-dot" style={{background: '#3E9EF8'}} />
          <span className="tb-dot" style={{background: '#F27084'}} />
          <span className="tb-dot" style={{background: '#52C484'}} />
          <span className="tb-btn">写想法</span>
          <span className="tb-btn">复制</span>
        </div>

        <div className="macro-thought-card" style={{opacity: showThought ? 1 : 0}}>
          <div className="macro-thought-label">我的想法 · 已同步至全局笔记</div>
          <div className="macro-thought-body">不争不是消极退让，而是顺势而为、润物无声的长期主义。</div>
        </div>
      </div>
    </div>
  );
}

export const buildAnnotations = tl => {
  const s = shot('annotations');
  const sec = document.querySelector('section[data-shot="annotations"]');
  const sheet = q('annotations', '.macro-sheet');
  const hl = q('annotations', '.macro-hl-wrap');

  tl.fromTo(sec, {opacity: 0}, {opacity: 1, duration: 0.35, ease: 'power2.out'}, s.start);
  tl.fromTo(q('annotations', '.reader-macro'), {x: 60, opacity: 0}, {x: 0, opacity: 1, duration: 0.7, ease: 'power3.out'}, s.start + 0.1);
  // Pull down sheet to reveal golden bookmark ribbon, then spring back cleanly at +2.125s
  tl.to(sheet, {y: 112, duration: 0.95, ease: 'power2.out'}, s.start + 0.85);
  tl.to(sheet, {y: 0, duration: 0.45, ease: 'power3.out'}, s.start + 2.05);
  // Highlight sweep from +3.2s to +4.2s
  onRender('annotations', local => {
    if (!hl) return;
    const p = clamp01((local - 3.0) / 0.85);
    hl.style.background = p <= 0
      ? 'transparent'
      : `linear-gradient(90deg, rgba(255, 212, 71, 0.48) ${Math.round(p * 100)}%, transparent ${Math.round(p * 100)}%)`;
  });
  tl.to(sec, {opacity: 0, duration: 0.35, ease: 'power2.in'}, s.end - 0.35);
};

/* ========== SHOT 5: ANALYTICS & LOCAL JSON BACKUP ========== */
export function AnalyticsView({shot: s}) {
  const verified = useShotState(l => l >= 4.125);
  return (
    <div className="s-stats">
      <div className="stats-left">
        <div className="en-eyebrow">{s.headlineEn}</div>
        <div className="zh-heading">{s.headline}</div>
        <div className="zh-sub">{s.description}</div>

        <div className="backup-card">
          <div style={{fontSize: 25, fontWeight: 700, color: '#1978F0'}}>本地 JSON 备份 · SHA-256 智能挂回</div>
          <div className="backup-flow">
            <div className="bf-node">
              <div className="bf-title">EasyLib-Backup.json</div>
              <div className="bf-sub">进度 · 划线 · 想法 · 书签 · 时长</div>
            </div>
            <div className="bf-arrow">→</div>
            <div className="bf-node">
              <div className="bf-title">PendingRestore 暂存</div>
              <div className="bf-sub">sha256: 9e956eba...84b7</div>
            </div>
          </div>
          <div className="verify-banner" style={{opacity: verified ? 1 : 0.25}}>
            <span>{verified ? '✓ 原书重新导入后自动挂回全部进度与 4 条想法' : '等待原书文件匹配 SHA-256...'}</span>
            <span>100% 本地</span>
          </div>
        </div>
      </div>

      <div className="stats-phone-wrap">
        <div className="phone-bezel">
          <img src="stats.png" alt="EasyLib Reading Stats" />
        </div>
      </div>
    </div>
  );
}

export const buildAnalytics = tl => {
  const s = shot('analytics');
  const sec = document.querySelector('section[data-shot="analytics"]');
  tl.fromTo(sec, {opacity: 0}, {opacity: 1, duration: 0.35, ease: 'power2.out'}, s.start);
  tl.fromTo(q('analytics', '.stats-left'), {x: -50, opacity: 0}, {x: 0, opacity: 1, duration: 0.75, ease: 'power3.out'}, s.start + 0.15);
  tl.fromTo(q('analytics', '.stats-phone-wrap'), {x: 60, opacity: 0}, {x: 0, opacity: 1, duration: 0.8, ease: 'power3.out'}, s.start + 0.2);
  tl.to(q('analytics', '.stats-phone-wrap'), {scale: 1.04, duration: 5.0, ease: 'none'}, s.start + 1.2);
  tl.to(sec, {opacity: 0, duration: 0.35, ease: 'power2.in'}, s.end - 0.35);
};

/* ========== SHOT 6: OUTRO ========== */
export function OutroView({shot: s}) {
  return (
    <div className="s-outro">
      <div className="outro-icon">
        <img src="app-icon.svg" alt="EasyLib" />
      </div>
      <div className="outro-en">{s.headlineEn}</div>
      <div className="outro-zh">{s.headline}</div>
      <div className="outro-url">{s.description}</div>
      <div className="outro-tags">iOS 17+ · SwiftUI &amp; SwiftData · Zero Dependencies · Free Apple ID Ready</div>
    </div>
  );
}

export const buildOutro = tl => {
  const s = shot('outro');
  const sec = document.querySelector('section[data-shot="outro"]');
  tl.fromTo(sec, {opacity: 0}, {opacity: 1, duration: 0.45, ease: 'power2.out'}, s.start);
  tl.fromTo(q('outro', '.outro-icon'), {scale: 0.84, opacity: 0}, {scale: 1, opacity: 1, duration: 0.75, ease: 'power3.out'}, s.start + 0.25);
  tl.fromTo(q('outro', '.outro-en'), {y: 26, opacity: 0}, {y: 0, opacity: 1, duration: 0.65, ease: 'power3.out'}, s.start + 0.55);
  tl.fromTo(q('outro', '.outro-zh'), {y: 22, opacity: 0}, {y: 0, opacity: 1, duration: 0.65, ease: 'power3.out'}, s.start + 0.85);
  tl.fromTo(q('outro', '.outro-url'), {y: 20, opacity: 0}, {y: 0, opacity: 1, duration: 0.6, ease: 'power2.out'}, s.start + 1.15);
  tl.fromTo(q('outro', '.outro-tags'), {opacity: 0}, {opacity: 1, duration: 0.6, ease: 'power2.out'}, s.start + 1.45);
  tl.to(q('outro', '.s-outro'), {scale: 1.025, duration: 3.6, ease: 'none'}, s.start + 1.6);
};
