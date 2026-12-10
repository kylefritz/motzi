import React from "react";

import { bakersNoteHtml } from "../../lib/bakersNoteHtml";

export default function BakersNote({ note }: { note: string | null }) {
  return (
    <div
      className="bakers-note"
      dangerouslySetInnerHTML={{ __html: bakersNoteHtml(note) }}
    />
  );
}
