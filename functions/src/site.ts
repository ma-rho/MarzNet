import { defineString, projectID } from 'firebase-functions/params';

/** Where the website is. The project's own address, until a better one is set. */
const siteUrl = defineString('SITE_URL', { default: '' });
export const site = () => (/^https:\/\/[a-z0-9.-]+$/.test(siteUrl.value()) ? siteUrl.value() : `https://${projectID.value()}.web.app`);

/** A page of the web app, such as /music/purchases. */
export const inWebApp = (page: string) => `${site()}/app${page}`;
