import { Link, Navigate, Outlet, useLocation } from "react-router-dom";
import { useAuth } from "../../app/useAuth";
import { hasModulePermission, type ModulePermission } from "../../app/permissions/permissions";

type RequireModulePermissionProps = {
  moduleKey: string;
  minimum?: ModulePermission;
};

export function RequireModulePermission({ moduleKey, minimum = "view" }: RequireModulePermissionProps) {
  const { admin } = useAuth();
  const location = useLocation();

  if (!admin) return <Navigate to="/login" replace state={{ from: location }} />;
  if (hasModulePermission(admin, moduleKey, minimum)) return <Outlet />;

  return (
    <section className="permission-denied" role="alert">
      <span className="eyebrow">ACCESS RESTRICTED</span>
      <h1>You don't have access to this area</h1>
      <p>Your administrator account doesn't have the required {moduleKey} permission.</p>
      <Link className="product-button product-button-secondary" to="/dashboard">Return to dashboard</Link>
    </section>
  );
}
