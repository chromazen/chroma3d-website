import { setCommercial, publicCommerce } from "./commercial";
import { createElement } from "react";
import { renderToReadableStream, renderToStaticMarkup } from "react-dom/server";
import { MotionConfig } from "motion/react";
import App from "./App";
import { headTags, origin, getPages } from "./seo";

import { fetchCatalog, setCatalog, catalogState } from "./catalog";
export async function prepareCatalog(url?:string,key?:string) {
  if (!!url !== !!key) throw Error("Both public Supabase settings are required");
  if(url && key) {
    setCatalog(await fetchCatalog(url,key));
    const response=await fetch(url+"/rest/v1/rpc/commercial_public",{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:"{}"});
    if(!response.ok) throw Error("Approved commercial content fetch failed");
    setCommercial(await response.json());
  }
  const pages=getPages();
  return {publicPaths:pages.map(p=>p.path),sitemapUrls:pages.filter(p=>p.indexable).map(p=>origin+p.path),
    commercialSnapshot:JSON.stringify(publicCommerce()).replaceAll("<","\\u003c"),
    snapshot:JSON.stringify(catalogState().items).replaceAll("<","\\u003c")};
}

export async function renderPage(path: string) {
  const head = renderToStaticMarkup(<>{headTags(path, true).map(({ tag, attrs, text }, i) =>
    createElement(tag, { ...attrs, key: i, "data-seo": "" }, text)
  )}</>);
  if (!getPages().some(p=>p.path===path)) {
    const fallback = path === "/404" ? '<main id="main"><h1>Page unavailable</h1><a href="/">Back to Chroma3D</a></main>' : "";
    return { head, body: `<div id="root">${fallback}</div>` };
  }
  const stream = await renderToReadableStream(
    <MotionConfig reducedMotion="user"><App initialPath={path} /></MotionConfig>,
    { onError(error) { throw error; } },
  );
  await stream.allReady;
  const html = await new Response(stream).text();
  return { head, body: `<div id="root" data-path="${path}">${html}</div>` };
}
