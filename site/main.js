(() => {
  "use strict";

  const toggle = document.querySelector(".nav-toggle");
  const nav = document.getElementById("site-nav");

  if (toggle && nav) {
    toggle.closest(".site-header").classList.add("nav-ready");
    const setOpen = (open) => {
      nav.classList.toggle("is-open", open);
      toggle.setAttribute("aria-expanded", String(open));
      toggle.querySelector(".sr-only").textContent = open ? "关闭导航" : "打开导航";
    };

    toggle.addEventListener("click", () => setOpen(!nav.classList.contains("is-open")));
    nav.addEventListener("click", (event) => {
      if (event.target.closest("a")) setOpen(false);
    });
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && nav.classList.contains("is-open")) {
        setOpen(false);
        toggle.focus();
      }
    });
  }

  const demoCatalog = {
    gallery: {
      eyebrow: "自绘原生 UI · Design System v0.2",
      title: "Design Gallery",
      desc: "多分区桌面组件展厅：展示中性 Slate/Zinc 色阶与经典桌面蓝、浅/深/极简/高对比 4 套主题、双密度切换，以及全套基础与组合桌面控件。",
      source: "https://github.com/zhimoe/nimi/tree/main/examples/design-gallery",
      doc: "https://github.com/zhimoe/nimi/blob/main/docs/design-system/README.md",
      docLabel: "设计规范 v0.2",
      light: "assets/design-gallery-light.png",
      dark: "assets/design-gallery-dark.png",
      alt: "Nimi Design Gallery — 自绘原生 UI Design System v0.2 界面",
      caption: "macOS Retina 渲染 · 纯 Nim 自绘原生 UI（零 WebView）"
    },
    envman: {
      eyebrow: "真实原生业务工具 · 跨平台演示",
      title: "EnvMan",
      desc: "纯 Nim 自绘的环境变量管理器：支持搜索筛选、PATH 路径展开与缺失检测、批量差异预览、快照回滚与 Windows 注册表 UAC 提权。",
      source: "https://github.com/zhimoe/nimi/tree/main/examples/envman",
      doc: "https://github.com/zhimoe/nimi/blob/main/examples/envman/README.md",
      docLabel: "示例说明",
      light: "assets/envman.png",
      dark: "assets/envman-dark.png",
      alt: "EnvMan — 纯 Nim 自绘跨平台环境变量管理器界面",
      caption: "纯 Nim 原生 UI · Windows 真实注册表 / macOS & Linux 内置演示模式"
    },
    notes: {
      eyebrow: "系统 WebView + 类型化 IPC",
      title: "Nimi Notes",
      desc: "本地优先 Markdown 笔记应用：网页界面沿用 Design System v0.2 中性冷灰与桌面蓝，Nim 负责自动保存、原生菜单与系统文件对话框。",
      source: "https://github.com/zhimoe/nimi/tree/main/examples/notes",
      doc: "https://github.com/zhimoe/nimi/blob/main/docs/12-notes-demo.md",
      docLabel: "实现说明",
      light: "assets/nimi-notes.png",
      dark: "assets/nimi-notes-dark.png",
      alt: "Nimi Notes — 系统 WebView + Nim 类型化 IPC Markdown 笔记界面",
      caption: "系统 WebView + 类型化 IPC · Design System v0.2 浅/深色自适应"
    }
  };

  const demoTabs = document.querySelectorAll("[data-demo]");
  const demoThemes = document.querySelectorAll("[data-demo-theme]");
  const demoImg = document.getElementById("demo-img");
  if (demoTabs.length && demoImg) {
    let curDemo = "gallery";
    let curTheme = "light";
    const eyebrow = document.getElementById("demo-eyebrow");
    const title = document.getElementById("demo-title");
    const desc = document.getElementById("demo-desc");
    const source = document.getElementById("demo-source");
    const docLink = document.getElementById("demo-doc");
    const caption = document.getElementById("demo-caption");

    const renderDemo = () => {
      const item = demoCatalog[curDemo];
      if (!item) return;
      eyebrow.textContent = item.eyebrow;
      title.textContent = item.title;
      desc.textContent = item.desc;
      source.href = item.source;
      docLink.href = item.doc;
      docLink.innerHTML = item.docLabel + ' <span aria-hidden="true">↗</span>';
      demoImg.src = curTheme === "dark" ? item.dark : item.light;
      demoImg.alt = item.alt;
      caption.textContent = item.caption;
      demoTabs.forEach((b) => {
        const active = b.dataset.demo === curDemo;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-selected", String(active));
      });
      demoThemes.forEach((b) => {
        b.classList.toggle("is-active", b.dataset.demoTheme === curTheme);
      });
    };

    demoTabs.forEach((b) => b.addEventListener("click", () => {
      curDemo = b.dataset.demo;
      renderDemo();
    }));
    demoThemes.forEach((b) => b.addEventListener("click", () => {
      curTheme = b.dataset.demoTheme;
      renderDemo();
    }));
  }

  if (!navigator.clipboard) return;

  document.querySelectorAll("[data-copy]").forEach((button) => {
    const target = document.querySelector(button.dataset.copy);
    if (!target) return;

    const label = button.textContent;
    let resetTimer;
    button.hidden = false;
    button.setAttribute("aria-live", "polite");

    button.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(target.textContent);
        button.textContent = "已复制";
      } catch {
        button.textContent = "复制失败";
      }
      clearTimeout(resetTimer);
      resetTimer = setTimeout(() => {
        button.textContent = label;
      }, 1400);
    });
  });
})();
