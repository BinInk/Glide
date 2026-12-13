(async () => {
  const root = document.querySelector('main');
  if (!root) return;
  let serial = 0;
  const failure = (element, detail) => {
    const label = document.createElement('small');
    label.textContent = '无法排版，已保留源码。' + String(detail).slice(0, 100);
    element.after(label);
  };
  const parseMath = (formula, display, parent) => {
    if (formula.length > 8000) throw new Error('公式过长');
    katex.render(formula, parent, { displayMode: display, output: 'mathml',
      trust: false, strict: 'error', maxExpand: 500, maxSize: 30, throwOnError: true });
  };
  mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true,
    maxTextSize: 24000, maxEdges: 300, htmlLabels: false, flowchart: { htmlLabels: false }, theme: 'neutral' });
  for (const code of root.querySelectorAll('pre[data-language]')) {
    const language = code.dataset.language;
    if (!['mermaid', 'tex', 'latex', 'math'].includes(language)) continue;
    try {
      if (serial++ >= 40) throw new Error('图表数量超过当前预览上限');
      const source = code.textContent;
      if (language === 'mermaid') {
        if (source.length > 24000 || /%%\s*\{|^\s*---/m.test(source)) throw new Error('内嵌配置或长度不受支持');
        const { svg } = await mermaid.render('mkdiagram' + serial, source);
        const image = document.createElement('img');
        image.alt = 'Mermaid 图表';
        image.dataset.rendered = 'mermaid';
        // SVG is displayed as an inert image, without a document scripting context.
        image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
        code.replaceWith(image);
      } else {
        const formula = document.createElement('div');
        parseMath(source, true, formula);
        code.replaceWith(formula);
      }
    } catch (error) { failure(code, error.message); }
  }
  // Only parse text nodes. Markdown code, links and existing formulas remain literal.
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  const nodes = [];
  while (walk.nextNode()) {
    const node = walk.currentNode;
    if (nodes.length < 3000 && node.data.includes('$') && !node.parentElement.closest('pre,code,math,a,small')) nodes.push(node);
  }
  for (const node of nodes) {
    const match = /(?<!\\)\$\$([\s\S]+?)\$\$|(?<!\\)\$(?!\s)([^\n$]+?)(?<!\s)\$/g;
    const fragment = document.createDocumentFragment();
    let last = 0, matched = false;
    for (const hit of node.data.matchAll(match)) {
      fragment.append(node.data.slice(last, hit.index));
      const span = document.createElement('span');
      try { parseMath(hit[1] ?? hit[2], hit[1] !== undefined, span); fragment.append(span); }
      catch { fragment.append(hit[0]); }
      last = hit.index + hit[0].length; matched = true;
    }
    if (matched) { fragment.append(node.data.slice(last)); node.replaceWith(fragment); }
  }
  root.dataset.completed = 'yes';
})().catch(error => {
  const note = document.createElement('small');
  note.textContent = '离线图文预览失败，仍可阅读源文。' + String(error.message).slice(0, 100);
  document.body.prepend(note);
});
