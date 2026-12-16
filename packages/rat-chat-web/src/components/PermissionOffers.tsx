import { normalizeOffers, type PermissionOffer, type PermissionOptionId } from "@/api/types";
import {
  Confirmation,
  ConfirmationAction,
  ConfirmationActions,
  ConfirmationRequest,
  ConfirmationTitle,
} from "@/components/ai-elements/confirmation";
import { ShieldAlertIcon } from "lucide-react";
import type { MouseEvent } from "react";
import { isTrustedClick } from "./chat-state";

export interface PermissionOffersProps {
  offers: PermissionOffer[];
  disabled: boolean;
  onRespond: (turnId: string, permissionId: string, optionId: PermissionOptionId) => void;
}

function optionVariant(optionId: PermissionOptionId): "default" | "secondary" | "outline" | "destructive" {
  if (optionId === "allow_once" || optionId === "allow_always") {
    return optionId === "allow_once" ? "default" : "secondary";
  }
  if (optionId === "reject_always") {
    return "destructive";
  }
  return "outline";
}

export function PermissionOffers({
  offers,
  disabled,
  onRespond,
}: PermissionOffersProps) {
  const groups = normalizeOffers(offers);
  if (!groups.length) return null;

  const handleActionClick = (
    event: MouseEvent<HTMLButtonElement>,
    turnId: string,
    permissionId: string,
    optionId: PermissionOptionId,
  ) => {
    if (!isTrustedClick(event.nativeEvent) || disabled) return;
    onRespond(turnId, permissionId, optionId);
  };

  return (
    <div aria-live="polite" className="mx-auto w-full max-w-3xl px-4 pb-2 space-y-2">
      {groups.map((group) => (
        <Confirmation
          approval={{ id: group.permission_id }}
          className="rat-glass-surface rounded-lg border-amber-500/35 bg-amber-500/5 px-3.5 py-2.5"
          key={`${group.turn_id}:${group.permission_id}`}
          state="approval-requested"
        >
          <ConfirmationTitle className="flex items-start gap-2 text-xs font-medium text-foreground">
            <ShieldAlertIcon className="mt-0.5 size-4 shrink-0 text-amber-500" />
            <span>{group.title}</span>
          </ConfirmationTitle>
          <ConfirmationRequest>
            <ConfirmationActions className="mt-2 flex-wrap">
              {group.options.map((opt) => (
                <ConfirmationAction
                  disabled={disabled}
                  key={opt.option_id}
                  onClick={(e) =>
                    handleActionClick(e, group.turn_id, group.permission_id, opt.option_id)
                  }
                  size="sm"
                  variant={optionVariant(opt.option_id)}
                >
                  {opt.label}
                </ConfirmationAction>
              ))}
            </ConfirmationActions>
          </ConfirmationRequest>
        </Confirmation>
      ))}
    </div>
  );
}
