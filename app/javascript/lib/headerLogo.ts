// The site header's logo (<img id="logo"> in layouts/application) is outside
// the React app. While the Pizza tab is open it shows the guest chef's logo;
// any other tab puts the Motzi logo back. The original src and alt are kept
// on the element (data-motzi-src / data-motzi-alt) the first time we swap.
export function showHeaderLogo(
  logo: { src: string; alt: string } | null,
  doc: Document = document
) {
  const img = doc.getElementById("logo") as HTMLImageElement | null;
  if (!img) return;
  if (img.dataset.motziSrc === undefined) {
    img.dataset.motziSrc = img.getAttribute("src") ?? "";
    img.dataset.motziAlt = img.getAttribute("alt") ?? "";
  }
  const src = logo ? logo.src : img.dataset.motziSrc;
  const alt = logo ? logo.alt : (img.dataset.motziAlt ?? "");
  if (img.getAttribute("src") !== src) img.setAttribute("src", src);
  img.setAttribute("alt", alt);
  img.classList.toggle("logo-guest", !!logo);
}
