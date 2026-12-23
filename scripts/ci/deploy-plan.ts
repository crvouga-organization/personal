/** Select existing inventory resources and images; this script never provisions anything. */
import { appendFileSync, readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import {
  deployableServices,
  loadServicesConfig,
  type InfraConfig,
} from '../../packages/infra/lib/services';

type Request = {
  event: string;
  action: string;
  paths: readonly string[];
  serviceId?: string;
  imageTag?: string;
  sha: string;
  recoverVault?: boolean;
};

export function deploymentPlan(config: InfraConfig, request: Request) {
  const { event, action, paths, sha } = request;
  if (
    !['auto', 'release', 'deploy', 'auth', 'unseal', 'smoke'].includes(action)
  )
    throw new Error(`Unknown deployment action: ${action}`);
  const services = deployableServices(config);
  const serviceId = request.serviceId ?? '';
  if (serviceId && !services.some((s) => s.id === serviceId))
    throw new Error(`Unknown deployable service: ${serviceId}`);
  const changed = (pattern: RegExp) => paths.some((p) => pattern.test(p));
  const shared = changed(
    /^(bun\.lock|package\.json|turbo\.json|tsconfig(?:\.strict)?\.json|\.dockerignore)$|^packages\/(admin-ui|assert|logger|secret-store|secret-string|vault)\//
  );
  const affected = services.filter((s) => {
    const directory = s.dockerfile?.slice(0, s.dockerfile.lastIndexOf('/') + 1);
    return directory && paths.some((p) => p.startsWith(directory));
  });
  const automatic = event === 'push' && action === 'auto';
  const build =
    event === 'schedule' ||
    action === 'release' ||
    (automatic && (shared || affected.length > 0));
  const vault =
    automatic &&
    (changed(/^packages\/vault-service\//) || !!request.recoverVault);
  const authChanged = changed(
    /^(bun\.lock|package\.json|tsconfig(?:\.strict)?\.json|\.dockerignore)$|^packages\/(auth-relay|admin-ui|assert|logger)\/|^packages\/infra\/tofu\/(auth[^/]*\/|modules\/auth-|foundation\/auth-relay\.tf|modules\/inventory\/)|^\.github\/(actions\/(deploy-auth|tofu)\/|workflows\/deploy\.yml$)|^scripts\/(ci\/(deploy-plan|deploy-preflight|auth-readiness)\.ts$|(?:tofu|atlas)-plan\.ts$)/
  );
  const auth =
    !!config.auth_relay?.enabled &&
    (action === 'auth' || (automatic && authChanged));
  const infrastructure =
    automatic &&
    changed(
      /^packages\/infra\/|^\.github\/|^scripts\/(ci\/|(?:tofu|atlas)-plan\.ts)/
    );
  const apply =
    build ||
    vault ||
    auth ||
    infrastructure ||
    action === 'deploy' ||
    action === 'unseal';
  let targets = build && automatic && !shared ? affected : services;
  if (event === 'schedule')
    targets = services.filter((s) => s.id === 'portfolio');
  else if (serviceId) targets = targets.filter((s) => s.id === serviceId);
  if (build && !targets.length)
    throw new Error('No services match this release');
  const imageTag = build
    ? sha
    : action === 'deploy'
      ? request.imageTag || 'latest'
      : '';
  if (imageTag && !/^[\w][\w.-]{0,127}$/.test(imageTag))
    throw new Error('Invalid image tag');
  return {
    apply,
    build,
    vault,
    auth,
    services:
      apply &&
      action !== 'unseal' &&
      action !== 'auth' &&
      (build || vault || infrastructure || action === 'deploy'),
    service_ids: targets.map((s) => s.id),
    image_tag: imageTag,
    smoke: action !== 'auth' || auth,
  };
}

if (import.meta.main) {
  const event = JSON.parse(
    readFileSync(process.env.GITHUB_EVENT_PATH!, 'utf8')
  );
  const sha = process.env.GITHUB_SHA!;
  const eventName = process.env.EVENT!;
  const action = process.env.ACTION!;
  const paths =
    eventName === 'push'
      ? execFileSync(
          'git',
          /^0+$/.test(event.before)
            ? ['ls-files']
            : ['diff', '--name-only', event.before, sha],
          {
            encoding: 'utf8',
          }
        )
          .trim()
          .split('\n')
      : [];
  let recoverVault = false;
  if (eventName === 'push') {
    try {
      const response = await fetch(
        `${process.env.VAULT_ADDR}/v1/sys/health?standbyok=true&perfstandbyok=true`,
        { method: 'GET', signal: AbortSignal.timeout(15_000) }
      );
      recoverVault = ![200, 429, 472, 473].includes(response.status);
    } catch {
      recoverVault = true;
    }
  }
  const plan = deploymentPlan(loadServicesConfig(), {
    event: eventName,
    action,
    paths,
    sha,
    recoverVault,
    serviceId: process.env.INPUT_ID,
    imageTag: process.env.INPUT_TAG,
  });
  for (const [key, value] of Object.entries(plan))
    appendFileSync(
      process.env.GITHUB_OUTPUT!,
      `${key}=${Array.isArray(value) ? JSON.stringify(value) : value}\n`
    );
  console.log(JSON.stringify(plan, null, 2));
}
