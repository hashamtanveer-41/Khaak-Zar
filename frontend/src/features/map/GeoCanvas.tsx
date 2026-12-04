import { lazy, Suspense } from "react";
import type { LiveMapProps } from "./LiveMap";
import { Spinner } from "@/components/ui";

const LiveMap = lazy(() => import("./LiveMap"));

export function GeoCanvas(props: LiveMapProps) {
  return (
    <Suspense
      fallback={
        <div className="geo-canvas" role="status">
          <Spinner />
          Loading map…
        </div>
      }
    >
      <LiveMap {...props} />
    </Suspense>
  );
}
