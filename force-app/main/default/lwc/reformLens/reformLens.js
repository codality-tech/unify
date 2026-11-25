/**
 * How the access lens shows a level the platform gives (ReformApi.recordAccess): words, an icon and
 * a colour, the same in every list and on the record a navigator is at. A record with no answer is
 * "Not known", never "Can't see": an inactive user, or a kind of record the platform does not
 * answer for, gets no answer.
 */
const LEVELS = {
    None: { text: "Can't see", icon: 'utility:hide', tone: 'slds-text-color_error' },
    Read: { text: 'Read', icon: 'utility:preview', tone: '' },
    Edit: { text: 'Edit', icon: 'utility:edit', tone: 'slds-text-color_success' },
    Delete: { text: 'Edit and delete', icon: 'utility:edit', tone: 'slds-text-color_success' },
    Transfer: { text: 'Edit, delete and transfer', icon: 'utility:edit', tone: 'slds-text-color_success' },
    All: { text: 'Full', icon: 'utility:unlock', tone: 'slds-text-color_success' }
};
const UNKNOWN = { text: 'Not known', icon: 'utility:question', tone: 'slds-text-color_weak' };

export function lensOf(level) {
    return LEVELS[level] || UNKNOWN;
}

// The users a lens can be pointed at: the platform answers for active users only.
export const LENS_USERS = { criteria: [{ fieldPath: 'IsActive', operator: 'eq', value: true }] };
