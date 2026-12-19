(function() {
  if (window.EasyLib) return;

  // Normalize viewport meta so EPUB files without a mobile viewport never zoom or drift on rotation.
  function ensureViewportMeta() {
    let meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement('meta');
      meta.name = 'viewport';
      (document.head || document.documentElement).appendChild(meta);
    }
    meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
  }
  ensureViewportMeta();

  const styleEl = document.createElement('style');
  styleEl.id = 'easylib-injected-style';
  (document.head || document.documentElement).appendChild(styleEl);

  function bodyRoot() {
    return document.body || document.documentElement;
  }

  function ensureContentWrapper() {
    let wrapper = document.getElementById('easylib-content');
    const root = bodyRoot();
    if (!wrapper && root) {
      wrapper = document.createElement('div');
      wrapper.id = 'easylib-content';
      while (root.firstChild) {
        wrapper.appendChild(root.firstChild);
      }
      root.appendChild(wrapper);
    }
    return wrapper;
  }

  let currentMode = 'paginated';
  let currentColumnCount = 1;
  let currentMargin = 22;
  let explicitViewportWidth = 0;
  let explicitViewportHeight = 0;
  let currentTopPad = 42;
  let currentBottomPad = 56;
  let scrollTimer = null;
  let selectionTimer = null;
  let touchStartX = 0;
  let touchStartY = 0;
  let touchStartTime = 0;
  let userInteractedSinceConfigure = false;
  let imageSettleTimer = null;

  function post(payload) {
    try {
      window.webkit.messageHandlers.easylib.postMessage(payload);
    } catch (e) {}
  }

  function computeViewportWidth() {
    if (explicitViewportWidth > 100) return explicitViewportWidth;
    return Math.max(window.innerWidth || document.documentElement.clientWidth || 375, 200);
  }

  function computeViewportHeight() {
    if (explicitViewportHeight > 100) return explicitViewportHeight;
    return Math.max(window.innerHeight || document.documentElement.clientHeight || 667, 200);
  }

  function collectTextNodes() {
    const root = document.getElementById('easylib-content') || bodyRoot();
    const nodes = [];
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        if (!node.nodeValue || node.nodeValue.length === 0) return NodeFilter.FILTER_REJECT;
        const parent = node.parentElement;
        if (!parent) return NodeFilter.FILTER_REJECT;
        if (parent.classList && parent.classList.contains('el-note-badge')) return NodeFilter.FILTER_REJECT;
        const tag = parent.tagName;
        if (tag === 'SCRIPT' || tag === 'STYLE') return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      }
    });
    let cur;
    let offset = 0;
    while ((cur = walker.nextNode())) {
      const len = cur.nodeValue.length;
      nodes.push({ node: cur, start: offset, end: offset + len });
      offset += len;
    }
    return nodes;
  }

  function captureVisibleCharOffset() {
    try {
      if (!document.caretRangeFromPoint) return -1;
      const vw = computeViewportWidth();
      const probePoints = [
        [Math.floor(vw * 0.25), currentTopPad + 18],
        [Math.floor(vw * 0.5), currentTopPad + 36],
        [Math.floor(vw * 0.5), Math.floor(computeViewportHeight() * 0.35)]
      ];
      const nodes = collectTextNodes();
      for (const [px, py] of probePoints) {
        const range = document.caretRangeFromPoint(px, py);
        if (!range || !range.startContainer) continue;
        for (const item of nodes) {
          if (item.node === range.startContainer) {
            return item.start + range.startOffset;
          }
        }
      }
    } catch (e) {}
    return -1;
  }

  function locatePageForCharOffset(charOffset) {
    if (charOffset < 0 || currentMode !== 'paginated') return -1;
    try {
      const nodes = collectTextNodes();
      for (const item of nodes) {
        if (charOffset >= item.start && charOffset <= item.end) {
          const localOffset = Math.min(Math.max(charOffset - item.start, 0), Math.max(item.node.nodeValue.length - 1, 0));
          const range = document.createRange();
          range.setStart(item.node, localOffset);
          range.setEnd(item.node, Math.min(localOffset + 1, item.node.nodeValue.length));
          const rect = range.getBoundingClientRect();
          if (rect && (rect.width > 0 || rect.height > 0)) {
            const vw = computeViewportWidth();
            const absLeft = rect.left + (window.scrollX || document.documentElement.scrollLeft || 0);
            return Math.max(Math.floor((absLeft + 2) / vw), 0);
          }
        }
      }
    } catch (e) {}
    return -1;
  }

  function locateScrollYForCharOffset(charOffset) {
    if (charOffset < 0 || currentMode !== 'scroll') return -1;
    try {
      const nodes = collectTextNodes();
      for (const item of nodes) {
        if (charOffset >= item.start && charOffset <= item.end) {
          const localOffset = Math.min(Math.max(charOffset - item.start, 0), Math.max(item.node.nodeValue.length - 1, 0));
          const range = document.createRange();
          range.setStart(item.node, localOffset);
          range.setEnd(item.node, Math.min(localOffset + 1, item.node.nodeValue.length));
          const rect = range.getBoundingClientRect();
          if (rect && (rect.width > 0 || rect.height > 0)) {
            const absTop = rect.top + (window.scrollY || document.documentElement.scrollTop || 0);
            return Math.max(absTop - currentTopPad - 4, 0);
          }
        }
      }
    } catch (e) {}
    return -1;
  }

  function buildChapterNavButton(id, kickerText, titleText, arrowText, isPrev) {
    const btn = document.createElement('button');
    btn.id = id;
    btn.className = 'el-chapter-nav-btn';
    btn.type = 'button';

    const arrow = document.createElement('span');
    arrow.className = 'el-next-arrow';
    arrow.textContent = arrowText;

    const textWrap = document.createElement('span');
    textWrap.style.cssText = 'min-width: 0; flex: 1;';

    const kicker = document.createElement('span');
    kicker.className = 'el-next-kicker';
    kicker.textContent = kickerText;

    const titleSpan = document.createElement('span');
    titleSpan.className = 'el-next-title';
    titleSpan.textContent = titleText;

    textWrap.appendChild(kicker);
    textWrap.appendChild(titleSpan);

    if (isPrev) {
      btn.appendChild(arrow);
      btn.appendChild(textWrap);
    } else {
      btn.appendChild(textWrap);
      btn.appendChild(arrow);
    }
    return btn;
  }

  function renderScrollChrome(cfg) {
    const existingHeader = document.getElementById('easylib-scroll-header');
    if (existingHeader && existingHeader.parentNode) {
      existingHeader.parentNode.removeChild(existingHeader);
    }
    const existingFooter = document.getElementById('easylib-scroll-footer');
    if (existingFooter && existingFooter.parentNode) {
      existingFooter.parentNode.removeChild(existingFooter);
    }

    if (currentMode !== 'scroll') return;

    const wrapper = ensureContentWrapper();
    const root = bodyRoot();
    if (cfg && cfg.hasPrevChapter && root) {
      const header = document.createElement('div');
      header.id = 'easylib-scroll-header';
      header.setAttribute('aria-hidden', 'true');
      const prevTitle = (cfg.prevChapterTitle && String(cfg.prevChapterTitle).trim())
        ? String(cfg.prevChapterTitle).trim()
        : '上一章';
      header.appendChild(
        buildChapterNavButton('easylib-prev-chapter-btn', '轻点返回上一章', prevTitle, '←', true)
      );
      if (wrapper && wrapper.parentNode === root) {
        root.insertBefore(header, wrapper);
      } else {
        root.appendChild(header);
      }
    }

    if (root) {
      const footer = document.createElement('div');
      footer.id = 'easylib-scroll-footer';
      footer.setAttribute('aria-hidden', 'true');
      if (cfg && cfg.hasNextChapter) {
        const nextTitle = (cfg.nextChapterTitle && String(cfg.nextChapterTitle).trim())
          ? String(cfg.nextChapterTitle).trim()
          : '下一章';
        footer.appendChild(
          buildChapterNavButton('easylib-next-chapter-btn', '继续上拉或轻点进入下一章', nextTitle, '→', false)
        );
      } else {
        const caption = document.createElement('div');
        caption.className = 'el-end-caption';
        caption.textContent = (cfg && cfg.isArticle) ? '— 全文完 —' : '— 已读完本书末尾 —';
        footer.appendChild(caption);
      }
      root.appendChild(footer);
    }
  }

  function updateCSS(cfg) {
    ensureViewportMeta();
    ensureContentWrapper();
    currentMode = cfg.mode || 'paginated';
    currentColumnCount = (currentMode === 'paginated' && cfg.columnCount === 2) ? 2 : 1;
    currentMargin = typeof cfg.margin === 'number' ? cfg.margin : 22;
    if (typeof cfg.viewportWidth === 'number' && cfg.viewportWidth > 100) {
      explicitViewportWidth = cfg.viewportWidth;
    }
    if (typeof cfg.viewportHeight === 'number' && cfg.viewportHeight > 100) {
      explicitViewportHeight = cfg.viewportHeight;
    }
    currentTopPad = typeof cfg.topPad === 'number' ? cfg.topPad : 42;
    currentBottomPad = typeof cfg.bottomPad === 'number' ? cfg.bottomPad : 56;

    const vw = computeViewportWidth();
    const vh = computeViewportHeight();
    const topPad = currentTopPad;
    const bottomPad = currentBottomPad;

    const accentHex = cfg.isDark ? '#D98A6C' : '#CC785C';
    const noteBadgeBg = cfg.isDark ? 'rgba(217, 138, 108, 0.22)' : 'rgba(204, 120, 92, 0.15)';
    // Semantic palette for structured digest/article documents (AIHOT, RSS, etc.)
    const docTitleHex = cfg.isDark ? '#FAF9F5' : '#141413';
    const docBodyHex = cfg.isDark ? '#CFCBC1' : '#3F3B36';
    const docSourceHex = cfg.isDark ? '#6EC6BA' : '#236B63';
    const docSourceBg = cfg.isDark ? 'rgba(110, 198, 186, 0.15)' : 'rgba(35, 107, 99, 0.10)';
    const docTimeHex = cfg.isDark ? '#DFB178' : '#8A5A2B';
    const docAccentHex = cfg.isDark ? '#E29273' : '#B85A3A';
    const docAccentBg = cfg.isDark ? 'rgba(217, 138, 108, 0.17)' : 'rgba(204, 120, 92, 0.12)';
    const docCardBg = cfg.isDark ? 'rgba(250, 249, 245, 0.05)' : 'rgba(255, 255, 255, 0.52)';
    const docCardBorder = cfg.isDark ? 'rgba(250, 249, 245, 0.12)' : 'rgba(120, 100, 80, 0.16)';
    const docLeadBg = cfg.isDark ? 'rgba(217, 138, 108, 0.09)' : 'rgba(204, 120, 92, 0.065)';
    const docQuoteBg = cfg.isDark ? 'rgba(250, 249, 245, 0.06)' : 'rgba(120, 100, 80, 0.07)';
    const darkImageRule = cfg.isDark
      ? `img, svg { opacity: 0.88; } a { color: ${docAccentHex} !important; }`
      : `a { color: ${docAccentHex} !important; }`;

    let layoutRules = '';
    if (currentMode === 'paginated') {
      // Lock column stride cleanly to native scrollView.bounds.width (vw):
      // 1-column uses column-width = vw; 2-column spread uses column-width = vw/2 with symmetrical column padding.
      const colWidth = currentColumnCount === 2 ? (vw / 2) : vw;
      const maxMediaH = Math.max(Math.floor(vh - topPad - bottomPad - 24), 80);
      layoutRules = `
        html {
          width: ${vw}px !important;
          min-width: ${vw}px !important;
          max-width: ${vw}px !important;
          height: ${vh}px !important;
          overflow-y: hidden !important;
          overflow-x: auto !important;
          margin: 0 !important;
          padding: 0 !important;
        }
        body {
          width: ${vw}px !important;
          min-width: ${vw}px !important;
          max-width: ${vw}px !important;
          height: ${vh}px !important;
          min-height: ${vh}px !important;
          max-height: ${vh}px !important;
          box-sizing: border-box !important;
          margin: 0 !important;
          padding: ${topPad}px 0px ${bottomPad}px 0px !important;
          column-width: ${colWidth}px !important;
          -webkit-column-width: ${colWidth}px !important;
          column-gap: 0px !important;
          -webkit-column-gap: 0px !important;
          column-fill: auto !important;
          -webkit-column-fill: auto !important;
          overflow-wrap: break-word !important;
        }
        #easylib-content {
          width: 100% !important;
          box-sizing: border-box !important;
          padding-left: ${currentMargin}px !important;
          padding-right: ${currentMargin}px !important;
          margin: 0 !important;
        }
        #easylib-content > :last-child {
          margin-bottom: 0 !important;
        }
        img, svg, figure {
          max-width: 100% !important;
          max-height: ${maxMediaH}px !important;
          height: auto !important;
          object-fit: contain;
          break-inside: avoid;
          -webkit-column-break-inside: avoid;
        }
      `;
    } else {
      layoutRules = `
        html {
          width: 100% !important;
          min-width: 0 !important;
          max-width: none !important;
          height: auto !important;
          overflow-x: hidden !important;
          overflow-y: visible !important;
          margin: 0 !important;
          padding: 0 !important;
        }
        body {
          width: 100% !important;
          min-width: 0 !important;
          max-width: none !important;
          height: auto !important;
          min-height: ${vh}px !important;
          max-height: none !important;
          column-width: auto !important;
          -webkit-column-width: auto !important;
          margin: 0 !important;
          padding: ${topPad}px 0px ${bottomPad + 24}px 0px !important;
          box-sizing: border-box !important;
          overflow-wrap: break-word !important;
        }
        #easylib-content {
          width: 100% !important;
          box-sizing: border-box !important;
          padding-left: ${currentMargin}px !important;
          padding-right: ${currentMargin}px !important;
          margin: 0 !important;
        }
        img, svg, figure {
          max-width: 100% !important;
          max-height: none !important;
          height: auto !important;
          object-fit: contain;
        }
        #easylib-scroll-header {
          width: 100% !important;
          box-sizing: border-box !important;
          padding: 4px ${currentMargin}px 22px ${currentMargin}px !important;
          margin: 0 !important;
        }
        #easylib-scroll-footer {
          width: 100% !important;
          box-sizing: border-box !important;
          padding: 32px ${currentMargin}px 24px ${currentMargin}px !important;
          margin: 0 !important;
        }
        .el-chapter-nav-btn {
          display: flex !important;
          align-items: center !important;
          justify-content: space-between !important;
          gap: 12px !important;
          width: 100% !important;
          box-sizing: border-box !important;
          padding: 15px 18px !important;
          border-radius: 14px !important;
          border: 1px solid ${cfg.isDark ? 'rgba(250,249,245,0.12)' : 'rgba(20,20,19,0.08)'} !important;
          background-color: ${cfg.isDark ? 'rgba(250,249,245,0.06)' : 'rgba(20,20,19,0.035)'} !important;
          color: ${cfg.fg} !important;
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif !important;
          font-size: 15px !important;
          line-height: 1.35 !important;
          text-align: left !important;
          cursor: pointer !important;
          -webkit-tap-highlight-color: transparent !important;
        }
        .el-chapter-nav-btn:active {
          opacity: 0.72 !important;
          transform: scale(0.985) !important;
        }
        .el-next-kicker {
          display: block !important;
          font-size: 11.5px !important;
          opacity: 0.62 !important;
          margin-bottom: 3px !important;
        }
        .el-next-title {
          display: block !important;
          font-size: 15px !important;
          font-weight: 600 !important;
          overflow: hidden !important;
          text-overflow: ellipsis !important;
          white-space: nowrap !important;
        }
        .el-next-arrow {
          flex-shrink: 0 !important;
          font-size: 16px !important;
          font-weight: 600 !important;
          color: ${accentHex} !important;
        }
        .el-end-caption {
          text-align: center !important;
          font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif !important;
          font-size: 12.5px !important;
          opacity: 0.48 !important;
          padding: 10px 0 !important;
        }
      `;
    }

    styleEl.textContent = `
      ${layoutRules}
      html, body {
        background-color: ${cfg.bg} !important;
        color: ${cfg.fg} !important;
        font-family: ${cfg.fontFamily} !important;
        font-size: ${cfg.fontSize}px !important;
        line-height: ${cfg.lineHeight} !important;
        -webkit-text-size-adjust: none !important;
        -webkit-touch-callout: none;
      }
      body * {
        color: inherit !important;
        background-color: transparent !important;
        font-family: inherit !important;
        line-height: inherit !important;
        max-width: 100% !important;
        box-sizing: border-box !important;
      }
      h1, h2, h3, h4, h5, h6 {
        color: ${cfg.fg} !important;
        break-after: avoid;
        -webkit-column-break-after: avoid;
      }
      p {
        text-align: justify;
        margin-top: 0;
        margin-bottom: 0.85em;
      }
      ${darkImageRule}
      /* Semantic document hierarchy overrides (beats body * inherit) */
      .el-doc-card, .entry-card {
        margin: 14px 0 !important;
        padding: 13px 14px !important;
        border-radius: 12px !important;
        background-color: ${docCardBg} !important;
        border: 1px solid ${docCardBorder} !important;
        break-inside: avoid;
        -webkit-column-break-inside: avoid;
      }
      .el-doc-lead {
        background-color: ${docLeadBg} !important;
        border-left: 3.5px solid ${docAccentHex} !important;
      }
      .el-doc-title, .entry-title {
        color: ${docTitleHex} !important;
        font-weight: 700 !important;
        font-size: 1.07em !important;
        line-height: 1.42 !important;
        text-align: left !important;
        margin: 0 0 6px 0 !important;
      }
      .el-doc-meta, .entry-meta {
        display: flex !important;
        flex-wrap: wrap !important;
        align-items: center !important;
        gap: 6px !important;
        margin: 0 0 8px 0 !important;
        font-size: 0.8em !important;
        color: ${docTimeHex} !important;
      }
      .el-doc-source {
        display: inline-block !important;
        color: ${docSourceHex} !important;
        background-color: ${docSourceBg} !important;
        padding: 2px 8px !important;
        border-radius: 999px !important;
        font-weight: 600 !important;
        font-size: 0.96em !important;
        line-height: 1.35 !important;
      }
      .el-doc-time {
        color: ${docTimeHex} !important;
        font-size: 0.94em !important;
        font-variant-numeric: tabular-nums !important;
      }
      .el-doc-body,
      .el-doc-card > p:not(.el-doc-title):not(.el-doc-meta):not(.el-doc-links),
      .entry-card > p:not(.entry-title):not(.entry-meta):not(.entry-links) {
        color: ${docBodyHex} !important;
        font-size: 0.96em !important;
        line-height: 1.72 !important;
        margin: 0 0 8px 0 !important;
      }
      .el-doc-links, .entry-links {
        display: flex !important;
        flex-wrap: wrap !important;
        align-items: center !important;
        gap: 8px !important;
        margin: 10px 0 0 0 !important;
        padding-top: 8px !important;
        border-top: 1px solid ${docCardBorder} !important;
      }
      .el-doc-link, .entry-links a {
        display: inline-block !important;
        text-decoration: none !important;
        font-size: 0.82em !important;
        font-weight: 600 !important;
        padding: 3px 10px !important;
        border-radius: 999px !important;
        line-height: 1.4 !important;
        color: ${docAccentHex} !important;
        background-color: ${docAccentBg} !important;
      }
      .el-doc-link-origin {
        color: ${docSourceHex} !important;
        background-color: ${docSourceBg} !important;
      }
      .el-doc-section-heading {
        color: ${docTitleHex} !important;
        border-left: 3.5px solid ${docAccentHex} !important;
        padding-left: 10px !important;
        margin: 1.15em 0 0.6em 0 !important;
      }
      .el-doc-quote, blockquote {
        background-color: ${docQuoteBg} !important;
        border-left: 3px solid ${docAccentHex} !important;
        color: ${docBodyHex} !important;
        padding: 10px 12px !important;
        border-radius: 8px !important;
      }
      .el-doc-flash-list {
        list-style: none !important;
        padding-left: 0 !important;
        margin: 0 !important;
      }
      .el-doc-flash-item {
        padding: 10px 0 !important;
        border-bottom: 1px solid ${docCardBorder} !important;
      }
      .el-doc-flash-title {
        color: ${docTitleHex} !important;
        font-weight: 600 !important;
        text-decoration: none !important;
      }
      .source-footer {
        margin-top: 20px !important;
        padding-top: 12px !important;
        border-top: 1px solid ${docCardBorder} !important;
        display: flex !important;
        flex-wrap: wrap !important;
        gap: 10px !important;
      }
      .source-footer a {
        display: inline-block !important;
        text-decoration: none !important;
        font-size: 0.84em !important;
        font-weight: 600 !important;
        padding: 4px 11px !important;
        border-radius: 999px !important;
        color: ${docAccentHex} !important;
        background-color: ${docAccentBg} !important;
      }
      mark.el-hl {
        color: inherit !important;
        border-radius: 3px;
        padding: 1px 0;
        cursor: pointer;
      }
      mark.el-hl-underline {
        background-color: transparent !important;
        text-decoration-line: underline !important;
        text-decoration-style: dashed !important;
        text-decoration-thickness: 1.4px !important;
        text-underline-offset: 5px !important;
      }
      span.el-note-badge {
        display: inline-flex;
        align-items: center;
        justify-content: center;
        font-size: 11px;
        line-height: 1;
        margin-left: 2px;
        padding: 1px 4px;
        border-radius: 6px;
        background-color: ${noteBadgeBg} !important;
        color: ${accentHex} !important;
        vertical-align: middle;
        user-select: none;
        -webkit-user-select: none;
      }
    `;

    // Force synchronous reflow so scrollWidth & page counts reflect the updated geometry immediately.
    const existingSpreadPad = document.getElementById('easylib-spread-pad');
    if (existingSpreadPad && existingSpreadPad.parentNode) {
      existingSpreadPad.parentNode.removeChild(existingSpreadPad);
    }

    // Manage scroll-mode chapter header & footer outside #easylib-content so text offsets/highlights are untouched.
    renderScrollChrome(cfg);
    const rootEl = bodyRoot();
    if (rootEl) void rootEl.offsetWidth;

    // In 2-column spread mode, pad an odd trailing column with a blank right-hand page
    // so scrollWidth is always an exact multiple of vw for crisp paging.
    if (currentMode === 'paginated' && currentColumnCount === 2) {
      const colWidth = vw / 2;
      const bodyW = document.body ? document.body.scrollWidth : 0;
      const rawWidth = Math.max(document.documentElement.scrollWidth, bodyW, vw);
      const colCount = Math.max(Math.ceil((rawWidth - 2) / colWidth), 1);
      if (colCount > 1 && colCount % 2 === 1) {
        const wrapper = ensureContentWrapper();
        const pad = document.createElement('div');
        pad.id = 'easylib-spread-pad';
        pad.setAttribute('aria-hidden', 'true');
        pad.style.cssText = 'break-before: column; -webkit-column-break-before: column; height: 1px; margin: 0; padding: 0; pointer-events: none;';
        wrapper.appendChild(pad);
        if (rootEl) void rootEl.offsetWidth;
      }
    }
  }

  function getPageMetrics() {
    const vw = computeViewportWidth();
    const vh = computeViewportHeight();
    const bodyEl = document.body;
    if (currentMode === 'paginated') {
      const totalWidth = Math.max(document.documentElement.scrollWidth, bodyEl ? bodyEl.scrollWidth : 0, vw);
      const totalPages = Math.max(Math.ceil((totalWidth - 2) / vw), 1);
      const scrollLeft = Math.max(window.scrollX || document.documentElement.scrollLeft || 0, 0);
      const pageIdx = Math.min(Math.max(Math.round(scrollLeft / vw), 0), totalPages - 1);
      const progress = totalPages <= 1 ? 0 : pageIdx / (totalPages - 1);
      return { progress, currentPage: pageIdx + 1, totalPages, vw };
    } else {
      const docHeight = Math.max(document.documentElement.scrollHeight, bodyEl ? bodyEl.scrollHeight : 0, vh);
      const maxScroll = Math.max(docHeight - vh, 1);
      const scrollTop = Math.max(window.scrollY || document.documentElement.scrollTop || 0, 0);
      const progress = Math.min(Math.max(scrollTop / maxScroll, 0), 1);
      const totalPages = Math.max(Math.ceil(docHeight / vh), 1);
      const currentPage = Math.min(Math.max(Math.floor(scrollTop / vh) + 1, 1), totalPages);
      return { progress, currentPage, totalPages, vw };
    }
  }

  function getVisibleExcerpt() {
    try {
      const vw = computeViewportWidth();
      const vh = computeViewportHeight();
      const x = Math.floor(vw * (currentColumnCount === 2 ? 0.25 : 0.5));
      const y = currentTopPad + 36;
      let text = '';
      if (document.caretRangeFromPoint) {
        const range = document.caretRangeFromPoint(x, y);
        if (range && range.startContainer) {
          const block = range.startContainer.nodeType === 3
            ? range.startContainer.parentElement
            : range.startContainer;
          if (block && block.textContent) {
            text = block.textContent.trim();
          }
        }
      }
      if (!text) {
        const root = document.getElementById('easylib-content') || bodyRoot();
        const candidates = root.querySelectorAll('p, h1, h2, h3, li, blockquote');
        const limit = Math.min(candidates.length, 40);
        for (let i = 0; i < limit; i++) {
          const el = candidates[i];
          const rect = el.getBoundingClientRect();
          if (rect.bottom > currentTopPad && rect.top < vh) {
            const candidateText = (el.textContent || '').trim();
            if (candidateText) {
              text = candidateText;
              break;
            }
          }
        }
        if (!text && candidates.length > 0) {
          text = (candidates[0].textContent || '').trim();
        }
      }
      return text.replace(/\s+/g, ' ').slice(0, 60);
    } catch (e) {
      return '';
    }
  }

  function reportProgress(includeExcerpt) {
    const m = getPageMetrics();
    const excerpt = (includeExcerpt === false) ? '' : getVisibleExcerpt();
    post({
      type: 'progress',
      progress: m.progress,
      currentPage: m.currentPage,
      totalPages: m.totalPages,
      excerpt: excerpt
    });
    return {
      progress: m.progress,
      currentPage: m.currentPage,
      totalPages: m.totalPages,
      excerpt: excerpt
    };
  }

  function seekToPageIndex(pageIndex) {
    const vw = computeViewportWidth();
    const m = getPageMetrics();
    const clamped = Math.min(Math.max(pageIndex, 0), m.totalPages - 1);
    window.scrollTo({ left: clamped * vw, top: 0, behavior: 'auto' });
    const after = getPageMetrics();
    return {
      progress: after.progress,
      currentPage: after.currentPage,
      totalPages: after.totalPages,
      excerpt: getVisibleExcerpt()
    };
  }

  function seekToProgress(progress, shouldReport) {
    const p = Math.min(Math.max(Number(progress) || 0, 0), 1);
    const vw = computeViewportWidth();
    const vh = computeViewportHeight();
    const bodyEl = document.body;
    if (currentMode === 'paginated') {
      const totalWidth = Math.max(document.documentElement.scrollWidth, bodyEl ? bodyEl.scrollWidth : 0, vw);
      const totalPages = Math.max(Math.ceil((totalWidth - 2) / vw), 1);
      const targetPage = Math.min(Math.max(Math.round(p * (totalPages - 1)), 0), totalPages - 1);
      window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
    } else {
      const docHeight = Math.max(document.documentElement.scrollHeight, bodyEl ? bodyEl.scrollHeight : 0, vh);
      const maxScroll = Math.max(docHeight - vh, 0);
      window.scrollTo({ left: 0, top: p * maxScroll, behavior: 'auto' });
    }
    const m = getPageMetrics();
    const res = {
      progress: m.progress,
      currentPage: m.currentPage,
      totalPages: m.totalPages,
      excerpt: getVisibleExcerpt()
    };
    if (shouldReport !== false) {
      post({
        type: 'progress',
        progress: res.progress,
        currentPage: res.currentPage,
        totalPages: res.totalPages,
        excerpt: res.excerpt
      });
    }
    return res;
  }

  function scrollToAnchor(anchorId) {
    if (!anchorId) return reportProgress();
    const el = document.getElementById(anchorId) || document.querySelector(`[name="${anchorId}"]`);
    if (!el) return reportProgress();
    if (currentMode === 'paginated') {
      const vw = computeViewportWidth();
      const rect = el.getBoundingClientRect();
      const absoluteLeft = rect.left + (window.scrollX || 0);
      const targetPage = Math.max(Math.floor((absoluteLeft + 2) / vw), 0);
      window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'auto' });
    } else {
      const rect = el.getBoundingClientRect();
      const absTop = rect.top + (window.scrollY || document.documentElement.scrollTop || 0);
      window.scrollTo({ left: 0, top: Math.max(absTop - currentTopPad - 8, 0), behavior: 'auto' });
    }
    return reportProgress();
  }

  function turnPage(delta) {
    if (currentMode === 'paginated') {
      const vw = computeViewportWidth();
      const m = getPageMetrics();
      const targetPage = (m.currentPage - 1) + delta;
      if (targetPage < 0) {
        post({ type: 'prevChapter' });
        return;
      }
      if (targetPage >= m.totalPages) {
        post({ type: 'nextChapter' });
        return;
      }
      window.scrollTo({ left: targetPage * vw, top: 0, behavior: 'smooth' });
      setTimeout(reportProgress, 260);
    } else {
      const vh = computeViewportHeight();
      const step = Math.floor(vh * 0.82) * delta;
      const curY = window.scrollY || document.documentElement.scrollTop || 0;
      const docHeight = Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0, vh);
      const maxScroll = Math.max(docHeight - vh, 0);
      if (delta < 0 && curY <= 12) {
        post({ type: 'prevChapter' });
        return;
      }
      if (delta > 0 && curY >= maxScroll - 16) {
        post({ type: 'nextChapter' });
        return;
      }
      window.scrollBy({ top: step, left: 0, behavior: 'smooth' });
      setTimeout(() => reportProgress(false), 320);
    }
  }

  function computeSelectionOffsets(range) {
    const nodes = collectTextNodes();
    let startOffset = -1;
    let endOffset = -1;
    for (const item of nodes) {
      if (item.node === range.startContainer) {
        startOffset = item.start + range.startOffset;
      }
      if (item.node === range.endContainer) {
        endOffset = item.start + range.endOffset;
      }
    }
    if (startOffset < 0 || endOffset <= startOffset) {
      const fullText = nodes.map(n => n.node.nodeValue).join('');
      const selected = range.toString();
      const found = fullText.indexOf(selected);
      if (found >= 0) {
        startOffset = found;
        endOffset = found + selected.length;
      } else {
        startOffset = 0;
        endOffset = selected.length;
      }
    }
    return { startOffset, endOffset };
  }

  function unwrapAllHighlights() {
    const badges = document.querySelectorAll('span.el-note-badge');
    badges.forEach(b => b.remove());
    const marks = document.querySelectorAll('mark.el-hl');
    marks.forEach(mark => {
      const parent = mark.parentNode;
      if (!parent) return;
      while (mark.firstChild) {
        parent.insertBefore(mark.firstChild, mark);
      }
      parent.removeChild(mark);
    });
    const root = bodyRoot();
    if (root && root.normalize) root.normalize();
  }

  function wrapRangeOffsets(hl) {
    const nodes = collectTextNodes();
    const fullText = nodes.map(n => n.node.nodeValue).join('');

    let start = hl.startOffset;
    let end = hl.endOffset;

    const sliceAtSaved = (start >= 0 && end > start && end <= fullText.length)
      ? fullText.slice(start, end)
      : '';

    if (!sliceAtSaved || sliceAtSaved.trim() !== hl.text.trim()) {
      const idx = fullText.indexOf(hl.text);
      if (idx >= 0) {
        start = idx;
        end = idx + hl.text.length;
      } else {
        return;
      }
    }

    const targets = [];
    for (const item of nodes) {
      if (item.end <= start || item.start >= end) continue;
      const localStart = Math.max(0, start - item.start);
      const localEnd = Math.min(item.node.nodeValue.length, end - item.start);
      if (localEnd > localStart) {
        targets.push({ node: item.node, localStart, localEnd });
      }
    }

    let lastMark = null;
    for (let i = targets.length - 1; i >= 0; i--) {
      const t = targets[i];
      const range = document.createRange();
      range.setStart(t.node, t.localStart);
      range.setEnd(t.node, t.localEnd);

      const mark = document.createElement('mark');
      mark.className = 'el-hl ' + (hl.style === 'underline' ? 'el-hl-underline' : 'el-hl-marker');
      mark.dataset.hlId = hl.id;
      if (hl.style === 'underline') {
        mark.style.setProperty('text-decoration-color', hl.underlineColor, 'important');
      } else {
        mark.style.setProperty('background-color', hl.bgColor, 'important');
      }

      try {
        range.surroundContents(mark);
        if (!lastMark) lastMark = mark;
      } catch (e) {}
    }

    if (hl.hasNote && lastMark && lastMark.parentNode) {
      const badge = document.createElement('span');
      badge.className = 'el-note-badge';
      badge.dataset.hlId = hl.id;
      badge.textContent = '注';
      lastMark.parentNode.insertBefore(badge, lastMark.nextSibling);
    }
  }

  function renderHighlights(list) {
    unwrapAllHighlights();
    if (!Array.isArray(list)) return;
    for (const hl of list) {
      wrapRangeOffsets(hl);
    }
  }

  function clearSelection() {
    const sel = window.getSelection();
    if (sel) sel.removeAllRanges();
    post({ type: 'selection', text: '' });
  }

  document.addEventListener('selectionchange', () => {
    clearTimeout(selectionTimer);
    selectionTimer = setTimeout(() => {
      const sel = window.getSelection();
      if (!sel || sel.isCollapsed || sel.rangeCount === 0) {
        post({ type: 'selection', text: '' });
        return;
      }
      const text = sel.toString().trim();
      if (!text) {
        post({ type: 'selection', text: '' });
        return;
      }
      const range = sel.getRangeAt(0);
      const offsets = computeSelectionOffsets(range);
      post({
        type: 'selection',
        text: text,
        startOffset: offsets.startOffset,
        endOffset: offsets.endOffset
      });
    }, 180);
  });

  document.addEventListener('touchstart', (e) => {
    userInteractedSinceConfigure = true;
    if (e.touches.length === 1) {
      touchStartX = e.touches[0].clientX;
      touchStartY = e.touches[0].clientY;
      touchStartTime = Date.now();
    }
  }, { passive: true });

  document.addEventListener('click', (e) => {
    const sel = window.getSelection();
    if (sel && !sel.isCollapsed && sel.toString().trim().length > 0) {
      return;
    }

    const hlTarget = e.target.closest ? e.target.closest('mark.el-hl, span.el-note-badge') : null;
    if (hlTarget && hlTarget.dataset.hlId) {
      e.preventDefault();
      e.stopPropagation();
      post({ type: 'highlightTapped', id: hlTarget.dataset.hlId });
      return;
    }

    const prevBtn = e.target.closest ? e.target.closest('#easylib-prev-chapter-btn') : null;
    if (prevBtn) {
      e.preventDefault();
      e.stopPropagation();
      post({ type: 'prevChapter' });
      return;
    }

    const nextBtn = e.target.closest ? e.target.closest('#easylib-next-chapter-btn') : null;
    if (nextBtn) {
      e.preventDefault();
      e.stopPropagation();
      post({ type: 'nextChapter' });
      return;
    }

    const linkTarget = e.target.closest ? e.target.closest('a') : null;
    if (linkTarget) return;

    const dt = Date.now() - touchStartTime;
    const dx = Math.abs(e.clientX - touchStartX);
    const dy = Math.abs(e.clientY - touchStartY);
    if (dt > 500 || dx > 14 || dy > 14) return;

    const imgTarget = e.target.closest ? e.target.closest('img') : null;
    if (imgTarget) {
      const rect = imgTarget.getBoundingClientRect();
      const src = imgTarget.currentSrc || imgTarget.getAttribute('src') || '';
      if (src && rect.width >= 44 && rect.height >= 44) {
        e.preventDefault();
        e.stopPropagation();
        post({
          type: 'imageTapped',
          src: src,
          alt: imgTarget.getAttribute('alt') || ''
        });
        return;
      }
    }

    const vw = computeViewportWidth();
    const ratio = e.clientX / vw;
    if (currentMode === 'paginated') {
      if (ratio < 0.28) {
        turnPage(-1);
      } else if (ratio > 0.72) {
        turnPage(1);
      } else {
        post({ type: 'toggleChrome' });
      }
    } else {
      post({ type: 'toggleChrome' });
    }
  });

  window.addEventListener('scroll', () => {
    // In scroll mode, native UIScrollViewDelegate drives throttled HUD updates & settle reporting
    // so JS never runs synchronous caretRangeFromPoint/layout work mid-scroll.
    if (currentMode === 'scroll') return;
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(() => reportProgress(true), 180);
  }, { passive: true });

  function attachLateImageProgressGuard(targetProgress) {
    if (currentMode !== 'scroll' || typeof targetProgress !== 'number' || targetProgress <= 0.02) return;
    const root = document.getElementById('easylib-content') || bodyRoot();
    const imgs = root.querySelectorAll('img');
    if (!imgs || imgs.length === 0) return;

    const configuredAt = Date.now();
    const onImgSettle = () => {
      if (userInteractedSinceConfigure || currentMode !== 'scroll') return;
      if (Date.now() - configuredAt > 1500) return;
      clearTimeout(imageSettleTimer);
      imageSettleTimer = setTimeout(() => {
        if (userInteractedSinceConfigure || currentMode !== 'scroll') return;
        seekToProgress(targetProgress, false);
      }, 40);
    };

    imgs.forEach((img) => {
      if (!img.complete) {
        img.addEventListener('load', onImgSettle, { once: true });
      }
    });
  }

  window.EasyLib = {
    configure(cfg) {
      userInteractedSinceConfigure = false;
      const anchorOffset = cfg.preserveAnchor ? captureVisibleCharOffset() : -1;
      const prevProgress = typeof cfg.fallbackProgress === 'number'
        ? cfg.fallbackProgress
        : getPageMetrics().progress;
      updateCSS(cfg);

      if (cfg.anchor) {
        return scrollToAnchor(cfg.anchor);
      }
      if (typeof cfg.initialProgress === 'number') {
        const res = seekToProgress(cfg.initialProgress, false);
        attachLateImageProgressGuard(cfg.initialProgress);
        return res;
      }
      if (anchorOffset >= 0) {
        if (currentMode === 'paginated') {
          const targetPage = locatePageForCharOffset(anchorOffset);
          if (targetPage >= 0) {
            return seekToPageIndex(targetPage);
          }
        } else if (currentMode === 'scroll') {
          const targetY = locateScrollYForCharOffset(anchorOffset);
          if (targetY >= 0) {
            window.scrollTo({ left: 0, top: targetY, behavior: 'auto' });
            return reportProgress(false);
          }
        }
      }
      return seekToProgress(prevProgress, false);
    },
    relayout(cfg) {
      const anchorOffset = captureVisibleCharOffset();
      const fallbackProgress = typeof cfg.fallbackProgress === 'number'
        ? cfg.fallbackProgress
        : getPageMetrics().progress;
      updateCSS(cfg);
      if (anchorOffset >= 0) {
        if (currentMode === 'paginated') {
          const targetPage = locatePageForCharOffset(anchorOffset);
          if (targetPage >= 0) {
            return seekToPageIndex(targetPage);
          }
        } else if (currentMode === 'scroll') {
          const targetY = locateScrollYForCharOffset(anchorOffset);
          if (targetY >= 0) {
            window.scrollTo({ left: 0, top: targetY, behavior: 'auto' });
            return reportProgress(false);
          }
        }
      }
      return seekToProgress(fallbackProgress, false);
    },
    updateScrollChrome(cfg) {
      renderScrollChrome(cfg);
    },
    syncAndMeasure(targetProgress) {
      if (typeof targetProgress === 'number') {
        return seekToProgress(targetProgress, false);
      }
      const m = getPageMetrics();
      if (currentMode === 'paginated') {
        const targetX = (m.currentPage - 1) * m.vw;
        window.scrollTo({ left: targetX, top: 0, behavior: 'auto' });
      }
      const settled = getPageMetrics();
      return {
        progress: settled.progress,
        currentPage: settled.currentPage,
        totalPages: settled.totalPages,
        excerpt: getVisibleExcerpt()
      };
    },
    renderHighlights,
    seekToProgress,
    scrollToAnchor,
    turnPage,
    clearSelection,
    reportProgress
  };
})();
