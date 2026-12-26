(()=>{
  const escHtml = s => String(s ?? '').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
  const ICON_FOLDER = `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"></path></svg>`;
  const ICON_DOC = `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"></path><polyline points="14 2 14 8 20 8"></polyline><line x1="16" y1="13" x2="8" y2="13"></line><line x1="16" y1="17" x2="8" y2="17"></line></svg>`;
  const ICON_ARROW = `<svg viewBox="0 0 24 24" width="10" height="10" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="9 18 15 12 9 6"></polyline></svg>`;

  const {toc, items, path, policy} = window.__mdvuBootstrap;
  delete window.__mdvuBootstrap;
  window.__mdvuInitialTOC = toc;
  window.__mdvuInitialVault = items;
  window.__mdvuCurrentPath = path;
  window.__mdvuNavMode = 'tree';

  const preserveReadingAnchor = mutate => window.__mdvuPreserveReadingAnchor ? window.__mdvuPreserveReadingAnchor(mutate) : mutate();

  window.__mdvuOnTOC = entries => renderTOC(entries);

  // Setup TOC sidebar
  function renderTOC(entries) {
    const container = document.getElementById('mdvu-toc-tree');
    if (container) window.__mdvuBuildTOCTree(container, entries || [], policy, id => window.__mdvuScrollToFragment?.(id));
  }

  function flattenVault(list, out = []) {
    (list || []).forEach(item => {
      if (item.is_dir) {
        if (item.children) flattenVault(item.children, out);
      } else {
        out.push(item);
      }
    });
    return out;
  }

  window.__mdvuWatchStatus = ok => {
    const button = document.getElementById('watch-status');
    button.hidden = ok;
    button.onclick = () => window.ipc?.postMessage('reload');
  };

  const vaultFiles = new Map();
  function selectVaultFile(path) {
    document.querySelector?.('.nav-file.active')?.classList.remove('active');
    const file = vaultFiles.get((path || '').replace(/\\/g, '/'));
    if (!file) return;
    file.classList.add('active');
    for (let folder = file.closest('.nav-folder-content'); folder; folder = folder.parentElement.closest('.nav-folder-content')) {
      folder.style.display = 'block';
      folder.previousElementSibling.querySelector('.nav-arrow')?.classList.add('expanded');
    }
    file.scrollIntoView({block:'nearest'});
  }

  // Setup Vault / File Navigator sidebar
  function renderVault(items, currentPath) {
    const container = document.getElementById('mdvu-nav-tree');
    if (!container) return;
    vaultFiles.clear();
    if (!items || !items.length) {
      container.innerHTML = '<div style="color:var(--muted);padding:16px 10px;text-align:center;font-size:12px;">No markdown files</div>';
      return;
    }
    const normCur = (currentPath || '').replace(/\\/g, '/');
    const isMatch = (itemPath) => {
      if (!normCur || !itemPath) return false;
      const normItem = itemPath.replace(/\\/g, '/');
      return normItem === normCur || normCur.endsWith('/' + normItem) || normItem.endsWith('/' + normCur);
    };
    const containsActive = (item) => {
      if (!item.is_dir) return isMatch(item.path);
      return (item.children || []).some(containsActive);
    };

    if (window.__mdvuNavMode === 'list') {
      const flat = flattenVault(items).sort((a, b) => {
        const la = a.rel_path || a.name;
        const lb = b.rel_path || b.name;
        return la.localeCompare(lb, undefined, { numeric: true, sensitivity: 'base' });
      });
      let h = '';
      flat.forEach(item => {
        const isAct = isMatch(item.path);
        const displayLabel = item.rel_path || item.name;
        h += `<div class="nav-item nav-file ${isAct ? 'active' : ''}" data-path="${escHtml(item.path)}" title="${escHtml(item.path)}">
          ${ICON_DOC} <span class="nav-item-label">${escHtml(displayLabel)}</span>
        </div>`;
      });
      container.innerHTML = h;
    } else {
      function buildTree(list, depth = 0) {
        let h = '';
        list.forEach(item => {
          if (item.is_dir) {
            const expanded = depth === 0 || containsActive(item);
            h += `<div class="nav-folder">
              <div class="nav-item nav-folder-header" title="${escHtml(item.path)}">
                <span class="nav-arrow ${expanded ? 'expanded' : ''}">${ICON_ARROW}</span> ${ICON_FOLDER} <span class="nav-item-label">${escHtml(item.name)}</span>
              </div>
              <div class="nav-folder-content" style="display:${expanded ? 'block' : 'none'}">
                ${item.children ? buildTree(item.children, depth + 1) : ''}
              </div>
            </div>`;
          } else {
            const isAct = isMatch(item.path);
            h += `<div class="nav-item nav-file ${isAct ? 'active' : ''}" data-path="${escHtml(item.path)}" title="${escHtml(item.path)}">
              <span style="width:12px;flex-shrink:0;"></span> ${ICON_DOC} <span class="nav-item-label">${escHtml(item.name)}</span>
            </div>`;
          }
        });
        return h;
      }
      container.innerHTML = buildTree(items, 0);

      container.querySelectorAll('.nav-folder-header').forEach(hdr => {
        hdr.addEventListener('click', () => {
          const content = hdr.nextElementSibling;
          const arrow = hdr.querySelector('.nav-arrow');
          if (content) {
            const isHidden = content.style.display === 'none';
            content.style.display = isHidden ? 'block' : 'none';
            if (arrow) arrow.classList.toggle('expanded', isHidden);
          }
        });
      });
    }

    container.querySelectorAll('.nav-file').forEach(fileEl => {
      vaultFiles.set(fileEl.dataset.path.replace(/\\/g, '/'), fileEl);
      fileEl.addEventListener('click', () => {
        const p = fileEl.getAttribute('data-path');
        if (p && window.ipc) {
          window.ipc.postMessage('open_path:' + p);
        }
      });
    });

    const activeEl = container.querySelector('.nav-item.active');
    if (activeEl) {
      activeEl.scrollIntoView({ block: 'nearest' });
    }
  }

  renderTOC(window.__mdvuInitialTOC);
  renderVault(window.__mdvuInitialVault, window.__mdvuCurrentPath);
  window.__mdvuUpdateNavigator = items => {
    window.__mdvuInitialVault = items;
    renderVault(items, window.__mdvuCurrentPath);
  };

  // Tree | List switcher
  const btnModeTree = document.getElementById('btn-nav-mode-tree');
  const btnModeList = document.getElementById('btn-nav-mode-list');
  btnModeTree?.addEventListener('click', () => {
    if (window.__mdvuNavMode === 'tree') return;
    window.__mdvuNavMode = 'tree';
    btnModeTree.classList.add('active');
    btnModeList?.classList.remove('active');
    renderVault(window.__mdvuInitialVault, window.__mdvuCurrentPath);
  });
  btnModeList?.addEventListener('click', () => {
    if (window.__mdvuNavMode === 'list') return;
    window.__mdvuNavMode = 'list';
    btnModeList.classList.add('active');
    btnModeTree?.classList.remove('active');
    renderVault(window.__mdvuInitialVault, window.__mdvuCurrentPath);
  });

  const tocSizing = policy;
  // TOC defaults and drag limits share the same policy with AppKit.
  function setupResizer(resizerId, cssVar, isLeft) {
    const resizer = document.getElementById(resizerId);
    if (!resizer) return;
    resizer.addEventListener('mousedown', (e) => {
      e.preventDefault();
      resizer.classList.add('dragging');
      const minW = isLeft ? tocSizing.minimumWidth : 180;
      const onMove = (ev) => {
        const maxW = Math.floor(window.innerWidth * (isLeft ? tocSizing.maximumFraction : 0.45));
        const w = isLeft ? ev.clientX : (window.innerWidth - ev.clientX);
        const clamped = Math.max(minW, Math.min(maxW, w));
        document.documentElement.style.setProperty(cssVar, clamped + 'px');
      };
      const onUp = () => {
        resizer.classList.remove('dragging');
        window.removeEventListener('mousemove', onMove);
        window.removeEventListener('mouseup', onUp);
      };
      window.addEventListener('mousemove', onMove);
      window.addEventListener('mouseup', onUp);
    });
  }
  setupResizer('mdvu-toc-resizer', '--toc-width', true);
  setupResizer('mdvu-nav-resizer', '--nav-width', false);

  window.__mdvuToggleTOCSidebar = (force) => {
    const aside = document.getElementById('mdvu-toc-sidebar');
    const btn = document.getElementById('btn-toc');
    if (!aside) return;
    const isHidden = typeof force === 'boolean' ? !force : !aside.classList.contains('hidden');
    preserveReadingAnchor(() => aside.classList.toggle('hidden', isHidden));
    if (btn) btn.classList.toggle('active', !isHidden);
  };

  window.__mdvuToggleNavSidebar = (force) => {
    const aside = document.getElementById('mdvu-navigator-sidebar');
    const btn = document.getElementById('btn-navigator');
    if (!aside) return;
    const isHidden = typeof force === 'boolean' ? !force : !aside.classList.contains('hidden');
    preserveReadingAnchor(() => aside.classList.toggle('hidden', isHidden));
    if (btn) btn.classList.toggle('active', !isHidden);
  };

  window.__mdvuToggleFullWidth = (force) => {
    const html = document.documentElement;
    const btn = document.getElementById('btn-full-width');
    const isFw = typeof force === 'boolean' ? force : !html.classList.contains('full-width');
    preserveReadingAnchor(() => {
      html.classList.toggle('full-width', isFw);
    });
    if (btn) btn.classList.toggle('active', isFw);
  };

  window.__mdvuSetTheme = (theme) => {
    document.documentElement.dataset.theme = theme;
    window.__mdvuRenderDiagrams?.({ all: true });
  };

  window.__mdvuSetZoom = (zoomFactor, formattedLabel) => {
    const val = document.getElementById('mdvu-zoom-val');
    if (val) val.value = formattedLabel || (Math.round(zoomFactor * 100) + '%');
    const outBtn = document.getElementById('btn-zoom-out');
    const inBtn = document.getElementById('btn-zoom-in');
    if (outBtn) outBtn.disabled = zoomFactor <= 0.105;
    if (inBtn) inBtn.disabled = zoomFactor >= 4.995;
    preserveReadingAnchor(() => {
      const wrap = document.getElementById('mdvu-article-wrap') || document.querySelector('article');
      if (wrap) wrap.style.zoom = zoomFactor;
    });
  };

  window.__mdvuUpdateHistory = (canBack, canFwd) => {
    const backBtn = document.getElementById('btn-back');
    const fwdBtn = document.getElementById('btn-forward');
    if (backBtn) {
      if (canBack) backBtn.removeAttribute('disabled');
      else backBtn.setAttribute('disabled', 'disabled');
    }
    if (fwdBtn) {
      if (canFwd) fwdBtn.removeAttribute('disabled');
      else fwdBtn.setAttribute('disabled', 'disabled');
    }
  };

  // About Modal controller
  const aboutBackdrop = document.getElementById('mdvu-about-backdrop');
  window.__mdvuShowAbout = () => {
    aboutBackdrop?.classList.add('visible');
  };
  window.__mdvuHideAbout = () => {
    aboutBackdrop?.classList.remove('visible');
  };
  document.getElementById('btn-about-close')?.addEventListener('click', () => window.__mdvuHideAbout());
  aboutBackdrop?.addEventListener('click', (e) => {
    if (e.target === aboutBackdrop) window.__mdvuHideAbout();
  });
  aboutBackdrop?.querySelectorAll('a[data-external]').forEach(a => {
    a.addEventListener('click', (e) => {
      e.preventDefault();
      const target = a.getAttribute('data-external');
      if (target) window.ipc?.postMessage('open_external:' + target);
    });
  });

  // Fast in-place document update (preserves shell, sidebars, and loaded JS runtimes)
  const historyPositions = [];
  let activeHistoryIndex = null, updateSequence = 0, pendingScroll = null;
  window.__mdvuUpdateDocument = (payload) => {
    const sequence = ++updateSequence;
    const mainEl = document.getElementById('mdvu-main-content');
    const maxScroll = mainEl ? Math.max(1, mainEl.scrollHeight - mainEl.clientHeight) : 1;
    const prevRatio = mainEl ? mainEl.scrollTop / maxScroll : 0;
    if (activeHistoryIndex != null && !pendingScroll) {
      historyPositions[activeHistoryIndex] = mainEl?.scrollTop ?? 0;
    }
    activeHistoryIndex = payload.historyIndex;
    if (payload.historyTruncateFrom != null) {
      historyPositions.length = Math.min(historyPositions.length, payload.historyTruncateFrom);
    }
    const savedY = payload.historyNavigation ? historyPositions[activeHistoryIndex] : undefined;
    const position = payload.preserveScroll && activeHistoryIndex != null && pendingScroll?.index === activeHistoryIndex
      ? pendingScroll
      : {
          index: activeHistoryIndex,
          y: savedY,
          fragment: savedY === undefined ? payload.fragment : null,
          ratio: payload.preserveScroll ? prevRatio : 0,
        };
    pendingScroll = position;

    if (payload.baseUrl !== undefined) {
      let baseEl = document.querySelector('head base');
      if (payload.baseUrl) {
        if (!baseEl) {
          baseEl = document.createElement('base');
          document.head.prepend(baseEl);
        }
        baseEl.setAttribute('href', payload.baseUrl);
      } else if (baseEl) {
        baseEl.remove();
      }
    }

    const article = document.querySelector('#mdvu-article-wrap article') || document.querySelector('article');
    if (article && payload.bodyHtml !== undefined) {
      window.__mdvuDisposeArticle?.();
      article.innerHTML = payload.bodyHtml;
    }

    if (payload.toc) {
      window.__mdvuInitialTOC = payload.toc;
      renderTOC(payload.toc);
    }
    if (payload.vaultName) {
      const vn = document.getElementById('nav-vault-name');
      if (vn) vn.textContent = payload.vaultName;
    }
    if (payload.vaultItems) {
      window.__mdvuInitialVault = payload.vaultItems;
    }
    if (payload.currentPath !== undefined) {
      window.__mdvuCurrentPath = payload.currentPath;
    }
    if (payload.vaultItems) renderVault(payload.vaultItems, window.__mdvuCurrentPath);
    else if (!payload.preserveScroll) selectVaultFile(window.__mdvuCurrentPath);

    if (payload.canBack !== undefined && payload.canFwd !== undefined) {
      window.__mdvuUpdateHistory(payload.canBack, payload.canFwd);
    }

    window.__mdvuInitArticle?.();
    requestAnimationFrame(() => requestAnimationFrame(() => {
      window.ipc?.postMessage('article_ready:' + JSON.stringify({generation:payload.generation,browserMs:performance.now()}));
    }));

    const findInput = document.getElementById('mdvu-find-input');
    if (findInput && findInput.value.trim() && window.__mdvuFind) {
      updateFindCount(window.__mdvuFind.search(findInput.value));
    }

    requestAnimationFrame(() => {
      if (sequence !== updateSequence) return;
      pendingScroll = null;
      if (position.fragment && window.__mdvuScrollToFragment?.(position.fragment, false)) return;
      if (mainEl) {
        const max = Math.max(1, mainEl.scrollHeight - mainEl.clientHeight);
        mainEl.scrollTo({top: position.y ?? max * position.ratio, behavior: 'instant'});
      }
    });
  };

  // Intercept article link clicks (external links -> system browser, relative .md -> open_rel_path)
  document.getElementById('mdvu-main-content')?.addEventListener('click', (evt) => {
    const anchor = evt.target.closest?.('a[href]');
    if (!anchor) return;
    const rawHref = anchor.getAttribute('href')?.trim();
    if (!rawHref || rawHref.startsWith('#')) return;
    const lower = rawHref.toLowerCase();
    if (lower.startsWith('javascript:') || lower.startsWith('vbscript:') || lower.startsWith('data:')) {
      evt.preventDefault();
      return;
    }
    if (lower.startsWith('http://') || lower.startsWith('https://') || lower.startsWith('mailto:')) {
      evt.preventDefault();
      window.ipc?.postMessage('open_external:' + rawHref);
      return;
    }
    if (lower.startsWith('file:')) return;
    const hashIndex = rawHref.indexOf('#');
    const beforeHash = hashIndex < 0 ? rawHref : rawHref.slice(0, hashIndex);
    const hashPart = hashIndex < 0 ? '' : rawHref.slice(hashIndex + 1);
    const pathPart = beforeHash.split('?')[0];
    if (/\.(md|markdown|mdown|mkd|txt)$/i.test(pathPart)) {
      evt.preventDefault();
      let decoded = pathPart;
      try { decoded = decodeURIComponent(pathPart); } catch {}
      let decodedHash = hashPart || '';
      if (decodedHash) {
        try { decodedHash = decodeURIComponent(decodedHash); } catch {}
      }
      window.ipc?.postMessage('open_rel_path:' + JSON.stringify({path: decoded, fragment: decodedHash || null}));
    }
  });

  // Wire Toolbar buttons
  document.getElementById('btn-back')?.addEventListener('click', () => window.ipc?.postMessage('go_back'));
  document.getElementById('btn-forward')?.addEventListener('click', () => window.ipc?.postMessage('go_forward'));
  document.getElementById('btn-toc')?.addEventListener('click', () => window.ipc?.postMessage('toggle_toc'));
  document.getElementById('btn-toc-close')?.addEventListener('click', () => window.ipc?.postMessage('toggle_toc'));
  document.getElementById('btn-navigator')?.addEventListener('click', () => window.ipc?.postMessage('toggle_nav'));
  document.getElementById('btn-nav-close')?.addEventListener('click', () => window.ipc?.postMessage('toggle_nav'));
  document.getElementById('btn-full-width')?.addEventListener('click', () => window.ipc?.postMessage('toggle_full_width'));
  document.getElementById('btn-zoom-in')?.addEventListener('click', () => window.ipc?.postMessage('zoom_in'));
  document.getElementById('btn-zoom-out')?.addEventListener('click', () => window.ipc?.postMessage('zoom_out'));

  const zoomInput = document.getElementById('mdvu-zoom-val');
  zoomInput?.addEventListener('focus', () => zoomInput.select());
  zoomInput?.addEventListener('dblclick', () => window.ipc?.postMessage('zoom_reset'));
  zoomInput?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      window.ipc?.postMessage('set_zoom:' + zoomInput.value);
      zoomInput.blur();
    } else if (e.key === 'Escape') {
      e.preventDefault();
      zoomInput.blur();
    }
  });
  zoomInput?.addEventListener('change', () => {
    window.ipc?.postMessage('set_zoom:' + zoomInput.value);
  });

  // Ctrl + Mouse Wheel smooth zoom & Mouse Side Buttons (Back/Forward)
  let wheelZoomDelta = 0, wheelZoomFrame = 0;
  window.addEventListener('wheel', (e) => {
    if (e.ctrlKey) {
      wheelZoomDelta += e.deltaY;
      if (!wheelZoomFrame) wheelZoomFrame = requestAnimationFrame(() => {
        if (wheelZoomDelta) window.ipc?.postMessage(wheelZoomDelta < 0 ? 'zoom_in' : 'zoom_out');
        wheelZoomDelta = 0; wheelZoomFrame = 0;
      });
    }
  }, { passive: true });

  window.addEventListener('mouseup', (e) => {
    if (e.button === 3) {
      e.preventDefault();
      window.ipc?.postMessage('go_back');
    } else if (e.button === 4) {
      e.preventDefault();
      window.ipc?.postMessage('go_forward');
    }
  });

  // Wire Find / Search Box with 80ms debounce (matches macOS NSSearchField responsiveness)
  const findInput = document.getElementById('mdvu-find-input');
  const findCount = document.getElementById('mdvu-find-count');
  let findDebounceTimer = null;
  const cancelFindDebounce = () => {
    if (findDebounceTimer !== null) clearTimeout(findDebounceTimer);
    findDebounceTimer = null;
  };

  function updateFindCount(res) {
    if (!findCount) return;
    const hasQuery = !!(findInput && findInput.value.trim());
    if (!hasQuery) {
      findCount.textContent = '';
      findCount.classList.remove('no-match');
    } else if (!res || res.count === 0) {
      findCount.textContent = '0/0';
      findCount.classList.add('no-match');
    } else {
      findCount.textContent = `${res.current}/${res.count}`;
      findCount.classList.remove('no-match');
    }
  }

  window.__mdvuFocusFind = () => {
    findInput?.focus();
    findInput?.select();
  };

  window.__mdvuFindNext = () => {
    if (window.__mdvuFind) updateFindCount(window.__mdvuFind.next());
  };

  window.__mdvuFindPrev = () => {
    if (window.__mdvuFind) updateFindCount(window.__mdvuFind.previous());
  };

  findInput?.addEventListener('input', () => {
    cancelFindDebounce();
    const val = findInput.value;
    if (!val || !val.trim()) {
      if (window.__mdvuFind) window.__mdvuFind.clear();
      updateFindCount({ count: 0, current: 0 });
      return;
    }
    findDebounceTimer = setTimeout(() => {
      findDebounceTimer = null;
      if (window.__mdvuFind) {
        updateFindCount(window.__mdvuFind.search(val));
      }
    }, 80);
  });

  findInput?.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      if (findDebounceTimer !== null) {
        cancelFindDebounce();
        if (window.__mdvuFind) updateFindCount(window.__mdvuFind.search(findInput.value));
        return;
      }
      if (window.__mdvuFind) {
        const res = e.shiftKey ? window.__mdvuFind.previous() : window.__mdvuFind.next();
        updateFindCount(res);
      }
    } else if (e.key === 'Escape') {
      e.preventDefault();
      cancelFindDebounce();
      if (window.__mdvuFind) window.__mdvuFind.clear();
      if (findInput) { findInput.value = ''; findInput.blur(); }
      updateFindCount(null);
    }
  });

  document.getElementById('btn-find-next')?.addEventListener('click', () => window.__mdvuFindNext());
  document.getElementById('btn-find-prev')?.addEventListener('click', () => window.__mdvuFindPrev());
  document.getElementById('btn-find-close')?.addEventListener('click', () => {
    cancelFindDebounce();
    if (window.__mdvuFind) window.__mdvuFind.clear();
    if (findInput) findInput.value = '';
    updateFindCount(null);
  });

  // Keyboard shortcut listener in webview
  window.addEventListener('keydown', (e) => {
    const ctrl = e.ctrlKey;
    if (e.key === 'Escape' && aboutBackdrop?.classList.contains('visible')) {
      e.preventDefault();
      window.__mdvuHideAbout();
      return;
    }
    if (ctrl && (e.key === 'f' || e.key === 'F')) {
      e.preventDefault();
      findInput?.focus();
      findInput?.select();
    } else if (e.key === 'F3' || (ctrl && (e.key === 'g' || e.key === 'G'))) {
      e.preventDefault();
      if (window.__mdvuFind) updateFindCount(e.shiftKey ? window.__mdvuFind.previous() : window.__mdvuFind.next());
    } else if (ctrl && (e.key === 'o' || e.key === 'O')) {
      e.preventDefault();
      if (e.shiftKey) {
        window.ipc?.postMessage('trigger_open_folder');
      } else {
        window.ipc?.postMessage('trigger_open_file');
      }
    } else if (ctrl && (e.key === 'r' || e.key === 'R')) {
      e.preventDefault();
      window.ipc?.postMessage('reload');
    } else if (ctrl && !e.shiftKey && (e.key === 'b' || e.key === 'B')) {
      e.preventDefault();
      window.ipc?.postMessage('toggle_toc');
    } else if (ctrl && e.shiftKey && (e.key === 'd' || e.key === 'D')) {
      e.preventDefault();
      window.ipc?.postMessage('toggle_nav');
    } else if (ctrl && e.shiftKey && (e.key === 'w' || e.key === 'W')) {
      e.preventDefault();
      window.ipc?.postMessage('toggle_full_width');
    } else if (ctrl && !e.shiftKey && (e.key === 'w' || e.key === 'W')) {
      e.preventDefault();
      if (aboutBackdrop?.classList.contains('visible')) {
        window.__mdvuHideAbout();
      } else {
        window.ipc?.postMessage('close_window');
      }
    } else if (ctrl && (e.key === '=' || e.key === '+')) {
      e.preventDefault();
      window.ipc?.postMessage('zoom_in');
    } else if (ctrl && (e.key === '-' || e.key === '_')) {
      e.preventDefault();
      window.ipc?.postMessage('zoom_out');
    } else if (ctrl && (e.key === '0')) {
      e.preventDefault();
      window.ipc?.postMessage('zoom_reset');
    } else if ((e.altKey && e.key === 'ArrowLeft') || (ctrl && e.key === '[')) {
      e.preventDefault();
      window.ipc?.postMessage('go_back');
    } else if ((e.altKey && e.key === 'ArrowRight') || (ctrl && e.key === ']')) {
      e.preventDefault();
      window.ipc?.postMessage('go_forward');
    } else if (e.key === 'F11') {
      e.preventDefault();
      window.ipc?.postMessage('toggle_fullscreen');
    } else if (e.key === 'Escape') {
      if (document.activeElement === findInput) {
        cancelFindDebounce();
        if (window.__mdvuFind) window.__mdvuFind.clear();
        findInput.value = '';
        updateFindCount(null);
        findInput.blur();
      }
    }
  });

  const media = matchMedia('(prefers-color-scheme:dark)');
  const reportSystemTheme = () => window.ipc?.postMessage('system_theme:' + (media.matches ? 'dark' : 'light'));
  media.addEventListener('change', reportSystemTheme);
  reportSystemTheme();
  document.getElementById('mdvu-open-btn')?.addEventListener('click', () => window.ipc?.postMessage('trigger_open_file'));
  document.getElementById('mdvu-open-folder-btn')?.addEventListener('click', () => window.ipc?.postMessage('trigger_open_folder'));

  // Notify host once the DOM and app.js have initialized so on-demand runtimes can be injected reliably
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => window.ipc?.postMessage('shell_ready'));
  } else {
    window.ipc?.postMessage('shell_ready');
  }
})();
