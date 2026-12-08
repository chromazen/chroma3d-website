import { ArrowUpRightIcon } from "@phosphor-icons/react";

const selectedWork = [
  {
    title: "Sri Mahalakshmi Devi",
    layout: "feature",
    medium: "Physical print",
    href: "/shop/mahalakshmi",
    image: "/workshop-poster.jpg",
    alt: "A hand steadies the printed sculpture on a gridded cutting mat, with loose pieces beside its lotus base.",
    width: 1280,
    height: 720,
  },
  {
    title: "Venkateshwara",
    layout: "study",
    medium: "Model render",
    href: "/shop/venkateshwara",
    image: "/venkateshwara-three-quarter.webp",
    srcSet: undefined,
    alt: "Three-quarter model render of Lord Venkateshwara.",
    width: 1200,
    height: 1200,
  },
];

export default function SelectedWork() {
  return (
    <section className="selected-work" aria-labelledby="work-heading">
      <h2 id="work-heading">Selected Work</h2>
      <div className="work-gallery">
        {selectedWork.map((work) => (
          <a className={`work-entry work-entry--${work.layout}`} href={work.href} key={work.href}>
            <div className="work-image">
              <img
                src={work.image}
                srcSet={work.srcSet}
                sizes={work.srcSet ? "(max-width: 620px) 42vw, 34vw" : undefined}
                width={work.width}
                height={work.height}
                loading="lazy"
                decoding="async"
                alt={work.alt}
              />
            </div>
            <div className="work-caption">
              <p>{work.medium}</p>
              <h3>{work.title}</h3>
              <ArrowUpRightIcon aria-hidden="true" />
            </div>
          </a>
        ))}
      </div>
    </section>
  );
}
